@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';
import 'package:mykhata/services/backup/backup_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../regression/lane1_db_test_support.dart';

void main() {
  late Future<void> Function() close;
  late Directory work;
  final service = BackupService();
  final txRepo = TransactionRepository();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    close = await openTestDatabase('backup_roundtrip');
    work = await Directory.systemTemp.createTemp('mykhata_backup_work_');
  });
  tearDownAll(() async {
    await close();
    try {
      await work.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    for (final t in ['transactions', 'accounts']) {
      await db.delete(t);
    }
    await db.delete('categories', where: 'id = ?', whereArgs: ['zq_food']);
    await AccountRepository().createAccount(
      testAccount('acc', 'Bank', balance: 1000),
    );
    await CategoryRepository().createCategory(
      testCategory('zq_food', 'Zq Food'),
    );
  });

  Future<void> expense(String id, double amount) {
    final d = DateTime(2024, 6, 1, 12);
    return txRepo.createTransaction(
      TransactionModel(
        id: id,
        type: 'expense',
        amount: amount,
        description: id,
        categoryId: 'zq_food',
        paymentMethod: 'UPI',
        accountId: 'acc',
        date: d,
        createdAt: d,
        updatedAt: d,
      ),
    );
  }

  /// Active transaction ids and the account balance, e.g. `a,b | 850.0`.
  Future<String> snapshot() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'transactions',
      where: 'deleted_at IS NULL',
      orderBy: 'id',
    );
    final balance = (await AccountRepository().getAccountById('acc'))!
        .currentBalance;
    return '${rows.map((r) => r['id']).join(',')} | $balance';
  }

  Map<String, List<int>> entriesOf(File zip) => {
    for (final e in ZipDecoder().decodeBytes(zip.readAsBytesSync()))
      if (e.isFile) e.name: e.readBytes()!.toList(),
  };

  Future<File> zipOf(Map<String, List<int>> entries) async {
    final archive = Archive();
    entries.forEach(
      (name, bytes) => archive.addFile(ArchiveFile.bytes(name, bytes)),
    );
    final file = File(
      p.join(work.path, 'crafted_${DateTime.now().microsecondsSinceEpoch}.zip'),
    );
    await file.writeAsBytes(ZipEncoder().encode(archive));
    return file;
  }

  test(
    'restore brings back exactly the data and balances at backup time',
    () async {
      await expense('a', 100.25);
      await expense('b', 49.75);
      final atBackup = await snapshot();
      expect(atBackup, 'a,b | 850.0');
      final zip = await service.createFullBackupPackage();

      // Changes made after the backup must disappear on restore.
      await expense('c', 300);
      await txRepo.softDeleteTransaction('a');
      expect(await snapshot(), 'b,c | 650.25');

      expect(
        await service.restoreFullBackupPackage(zip),
        isTrue,
        reason: service.lastRestoreError,
      );
      expect(service.lastRestoreError, isNull);
      expect(await snapshot(), atBackup);

      // The restored database is fully usable: new writes still move balances.
      await expense('d', 50);
      expect(await snapshot(), 'a,b,d | 800.0');
      await zip.delete();
    },
  );

  test('a backup whose database does not match its checksum is rejected and data is untouched', () async {
    await expense('a', 10);
    final entries = entriesOf(await service.createFullBackupPackage());
    final db = entries[AppConstants.dbFileName]!;
    db[db.length - 1] ^= 0xFF;
    final before = await snapshot();

    final zip = await zipOf(entries);
    await expectLater(
      service.verifyBackupArchive(zip),
      throwsA(isA<BackupException>()),
    );
    expect(await service.restoreFullBackupPackage(zip), isFalse);
    expect(service.lastRestoreError, contains('integrity'));
    expect(await snapshot(), before);
  });

  test('a backup from another app is rejected', () async {
    final entries = entriesOf(await service.createFullBackupPackage());
    final manifest = jsonDecode(
      utf8.decode(entries[AppConstants.backupManifestFileName]!),
    ) as Map<String, dynamic>;
    manifest['appName'] = 'SomethingElse';
    entries[AppConstants.backupManifestFileName] = utf8.encode(
      jsonEncode(manifest),
    );
    expect(
      await service.restoreFullBackupPackage(await zipOf(entries)),
      isFalse,
    );
    expect(service.lastRestoreError, contains('not a MyKhata backup'));
  });

  test('a backup that fails checks after the swap is rolled back to the previous data', () async {
    await expense('a', 10);
    final entries = entriesOf(await service.createFullBackupPackage());

    // A database that passes the pre-swap checks (valid file, right schema,
    // matching checksum) but holds a transaction pointing at a missing account.
    final staged = File(
      p.join(work.path, 'staged_${DateTime.now().microsecondsSinceEpoch}.db'),
    );
    await staged.writeAsBytes(entries[AppConstants.dbFileName]!);
    final raw = await databaseFactoryFfi.openDatabase(
      staged.path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await raw.execute('PRAGMA foreign_keys = OFF');
    await raw.update('transactions', {'account_id': 'missing_account'});
    await raw.close();
    final bytes = await staged.readAsBytes();
    entries[AppConstants.dbFileName] = bytes;
    final manifest = jsonDecode(
      utf8.decode(entries[AppConstants.backupManifestFileName]!),
    ) as Map<String, dynamic>;
    manifest['dbChecksum'] = sha256.convert(bytes).toString();
    entries[AppConstants.backupManifestFileName] = utf8.encode(
      jsonEncode(manifest),
    );

    await expense('after', 5);
    final before = await snapshot();

    expect(
      await service.restoreFullBackupPackage(await zipOf(entries)),
      isFalse,
    );
    expect(service.lastRestoreError, contains('previous data was kept'));
    expect(await snapshot(), before);
    final db = await DatabaseHelper.instance.database;
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });
}
