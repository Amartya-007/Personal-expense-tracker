// Backup and restore of the tiffin tables.
// Validates: Requirements 14.1, 14.2, 14.3, 16.7, 17.8
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/bulk_skip_planner.dart';
import 'package:mykhata/domain/tiffin/ledger.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:mykhata/domain/tiffin/validators.dart';
import 'package:mykhata/services/backup/backup_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/tiffin_test_support.dart';

void main() {
  late Directory tempDir;
  final service = BackupService();
  final repo = TiffinRepository(now: TestClock().call);

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await DatabaseHelper.instance.close();
    tempDir = await Directory.systemTemp.createTemp('mykhata_tiffin_backup_');
    DatabaseHelper.setCustomDatabasePath(p.join(tempDir.path, 'mykhata.db'));
    await DatabaseHelper.instance.database;
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  /// Provider, two periods, a schedule, mixed statuses and one bulk skip.
  Future<void> seedFullTiffin() async {
    await repo.saveProvider(
      name: 'Home Tiffin',
      policy: const CreditPolicy(CreditPolicyType.carryAll),
    );
    await repo.createPeriod(start: '2025-05-01', end: '2025-05-31', allocation: 10);
    await repo.createPeriod(start: '2025-06-01', end: '2025-06-30', allocation: 10);
    await repo.saveSchedule(
      effectiveFrom: '2025-01-01',
      byWeekday: {
        for (var d = 1; d <= 7; d++)
          d: const [
            SlotInput(name: 'Breakfast', minutes: 480),
            SlotInput(name: 'Lunch', minutes: 780),
          ],
      },
    );
    final slots = (await repo.loadConfig())!.versions.first.slotsByWeekday[1]!;
    final breakfast = slots[0].key;
    final lunch = slots[1].key;

    await repo.setMealStatus(
      date: '2025-05-05',
      slotKey: lunch,
      status: MealStatus.taken,
      actualMinutes: 720,
    );
    await repo.setMealStatus(
      date: '2025-05-06',
      slotKey: breakfast,
      status: MealStatus.skipped,
      reason: 'away',
    );
    await repo.setMealStatus(
      date: '2025-06-02',
      slotKey: lunch,
      status: MealStatus.taken,
      actualMinutes: 800,
    );
    await repo.setMealStatus(
      date: '2025-06-10',
      slotKey: breakfast,
      status: MealStatus.cancelled,
    );

    const scope = BulkScope(type: BulkScopeType.all);
    final plan = await repo.previewBulkSkip(
      start: '2025-06-20',
      end: '2025-06-22',
      scope: scope,
    );
    await repo.applyBulkSkip(
      plan: plan,
      overwriteTaken: false,
      start: '2025-06-20',
      end: '2025-06-22',
      scope: scope,
      reason: 'trip',
    );
  }

  Future<Map<String, List<Map<String, Object?>>>> snapshot() async =>
      snapshotTables(await DatabaseHelper.instance.database, allTiffinTables);

  /// What the screens show for a month: per-period balance and meal counts.
  Future<Map<String, Object?>> displayed(String month) async {
    final m = await repo.loadMonth(month);
    return {
      for (final e in m.totals.entries)
        e.key: [
          PeriodSummary.from(
            e.value,
            skipped: m.statusCounts[e.key]?[MealStatus.skipped] ?? 0,
            pending: m.statusCounts[e.key]?[MealStatus.pending] ?? 0,
          ).available,
          m.statusCounts[e.key]?.map((k, v) => MapEntry(k.name, v)),
        ],
    };
  }

  Future<File> zipOf(Map<String, List<int>> entries) async {
    final archive = Archive();
    entries.forEach((name, bytes) {
      archive.addFile(ArchiveFile.bytes(name, bytes));
    });
    final file = File(p.join(tempDir.path, 'v8_backup.zip'));
    await file.writeAsBytes(ZipEncoder().encode(archive));
    return file;
  }

  test('backup then restore keeps every tiffin table identical', () async {
    await seedFullTiffin();
    final before = await snapshot();
    final bulkBefore = (await repo.bulkOperations()).map((b) => b.toMap()).toList();
    final configBefore = await repo.loadConfig();
    final mayBefore = await displayed('2025-05');
    final juneBefore = await displayed('2025-06');
    expect(before['tiffin_meal_entries'], isNotEmpty);
    expect(before['tiffin_bulk_operations'], hasLength(1));

    final zip = await service.createFullBackupPackage();

    // Change the data after the backup so a no-op restore would be caught.
    final slotKey = configBefore!.versions.first.slotsByWeekday[1]!.first.key;
    await repo.setMealStatus(
      date: '2025-06-03',
      slotKey: slotKey,
      status: MealStatus.taken,
      actualMinutes: 500,
    );
    expect(await snapshot(), isNot(equals(before)));

    expect(await service.restoreFullBackupPackage(zip), isTrue);

    expect(await snapshot(), equals(before));
    expect(
      (await repo.bulkOperations()).map((b) => b.toMap()).toList(),
      equals(bulkBefore),
    );
    final configAfter = (await repo.loadConfig())!;
    expect(configAfter.provider.name, configBefore.provider.name);
    expect(configAfter.periods.map((x) => x.id), configBefore.periods.map((x) => x.id));
    expect(
      configAfter.versions.map((v) => v.slotsByWeekday.length),
      configBefore.versions.map((v) => v.slotsByWeekday.length),
    );
    expect(await displayed('2025-05'), equals(mayBefore));
    expect(await displayed('2025-06'), equals(juneBefore));
  });

  test('ledger totals after restore match the displayed balances', () async {
    await seedFullTiffin();
    final zip = await service.createFullBackupPackage();
    expect(await service.restoreFullBackupPackage(zip), isTrue);

    final db = await DatabaseHelper.instance.database;
    final config = (await repo.loadConfig())!;
    final month = await repo.loadMonth('2025-06');
    for (final period in config.periods) {
      final sum = Sqflite.firstIntValue(
        await db.rawQuery(
          'SELECT COALESCE(SUM(amount), 0) FROM tiffin_credit_ledger WHERE period_id = ?',
          [period.id],
        ),
      );
      final totals = month.totals[period.id]!;
      expect(totals.balance, sum, reason: period.id);
      expect(
        PeriodSummary.from(totals, skipped: 0, pending: 0).available,
        sum,
        reason: period.id,
      );
    }
  });

  test('a backup made at v8 restores with empty tiffin tables', () async {
    // Data that the restore must replace.
    await seedFullTiffin();
    expect((await snapshot())['tiffin_meal_entries'], isNotEmpty);

    // Build a v8 database file: current schema minus the tiffin tables.
    final v8Path = p.join(tempDir.path, 'v8.db');
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(v8Path);
    final v8 = await DatabaseHelper.instance.database;
    for (final t in allTiffinTables.reversed) {
      await v8.execute('DROP TABLE IF EXISTS $t');
    }
    await v8.execute('PRAGMA user_version = 8');
    await v8.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    await DatabaseHelper.instance.close();
    final dbBytes = await File(v8Path).readAsBytes();

    // Back to the app database, then restore the v8 package over it.
    DatabaseHelper.setCustomDatabasePath(p.join(tempDir.path, 'mykhata.db'));
    final zip = await zipOf({
      AppConstants.backupManifestFileName: utf8.encode(
        jsonEncode({
          'version': AppConstants.backupVersion,
          'dbVersion': 8,
          'appName': AppConstants.appName,
          'dbChecksum': sha256.convert(dbBytes).toString(),
        }),
      ),
      AppConstants.dbFileName: dbBytes,
    });

    expect(await service.restoreFullBackupPackage(zip), isTrue);

    final db = await DatabaseHelper.instance.database;
    expect(
      Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')),
      DatabaseHelper.schemaVersion,
    );
    final after = await snapshot();
    for (final t in allTiffinTables) {
      expect(after[t], isEmpty, reason: t);
    }
    expect(await repo.loadConfig(), isNull);
    final month = await repo.loadMonth('2025-06');
    expect(month.config, isNull);
    expect(month.entries, isEmpty);
    expect(month.totals, isEmpty);
    expect(await repo.bulkOperations(), isEmpty);
  });
}
