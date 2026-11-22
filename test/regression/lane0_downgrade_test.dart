@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory dir;
  late String path;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mykhata_lane0_downgrade_');
    path = p.join(dir.path, AppConstants.dbFileName);

    // A database as a newer app version would leave it: our schema, some
    // user data, and a higher user_version.
    DatabaseHelper.setCustomDatabasePath(path);
    final db = await DatabaseHelper.instance.database;
    final now = DateTime(2026, 1, 1).millisecondsSinceEpoch;
    await db.insert('accounts', {
      'id': 'acc',
      'name': 'SBI',
      'current_balance': 150000,
      'initial_balance': 150000,
      'created_at': now,
      'updated_at': now,
    });
    await db.execute('PRAGMA user_version = 99');
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('a newer database is not opened, not changed, and copied', () async {
    final before = await File(path).readAsBytes();

    DatabaseHelper.setCustomDatabasePath(path);
    await expectLater(
      DatabaseHelper.instance.database,
      throwsA(
        isA<DatabaseDowngradeException>()
            .having((e) => e.foundVersion, 'foundVersion', 99)
            .having(
              (e) => e.supportedVersion,
              'supportedVersion',
              DatabaseHelper.schemaVersion,
            ),
      ),
    );
    // Asking again reports the same error without reopening the file.
    await expectLater(
      DatabaseHelper.instance.database,
      throwsA(isA<DatabaseDowngradeException>()),
    );

    expect(await File(path).readAsBytes(), before);

    final copies = dir
        .listSync()
        .map((f) => p.basename(f.path))
        .where((n) => n.startsWith('mykhata_downgrade_') && n.endsWith('.db'))
        .toList();
    expect(copies, hasLength(1));

    // The data is still there, untouched.
    final raw = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false, readOnly: true),
    );
    addTearDown(raw.close);
    expect(
      Sqflite.firstIntValue(await raw.rawQuery('PRAGMA user_version')),
      99,
    );
    expect(await raw.query('accounts'), hasLength(1));
  });
}
