import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/account_model.dart';
import 'package:mykhata/data/models/khata_entry_model.dart';
import 'package:mykhata/data/repositories/khata_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
void main() {
  late Directory tempDir;
  late KhataRepository khata;

  Future<int> balancePaise(String id) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('accounts', where: 'id = ?', whereArgs: [id]);
    return (rows.first['current_balance'] as num).round();
  }

  Future<int> count(String table) async {
    final db = await DatabaseHelper.instance.database;
    final r = await db.rawQuery('SELECT COUNT(*) AS n FROM $table');
    return r.first['n'] as int;
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('mykhata_lane2_');
  });

  setUp(() async {
    await DatabaseHelper.instance.close();
    final path = p.join(tempDir.path, 't${DateTime.now().microsecondsSinceEpoch}.db');
    DatabaseHelper.setCustomDatabasePath(path);
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now();
    await db.insert(
      'accounts',
      AccountModel(
        id: 'acc',
        name: 'Bank',
        currentBalance: 1000.10,
        initialBalance: 1000.10,
        createdAt: now,
        updatedAt: now,
      ).toMap(),
    );
    khata = KhataRepository();
  });

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('deleting a person reverses their account effects', () async {
    final person = await khata.createPerson(name: 'Rohan');
    final start = await balancePaise('acc');
    await khata.addEntry(personId: person.id, type: KhataEntryType.lent, amount: 100.05, date: DateTime.now(), accountId: 'acc');
    await khata.addEntry(personId: person.id, type: KhataEntryType.borrowed, amount: 20.10, date: DateTime.now(), accountId: 'acc');
    expect(await balancePaise('acc'), isNot(start));

    await khata.deletePerson(person.id);
    expect(await balancePaise('acc'), start);
    expect(await count('khata_entries'), 0);
    expect(await count('khata_people'), 0);
  });
}