import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/account_model.dart';
import 'package:mykhata/data/models/expense_split_model.dart';
import 'package:mykhata/data/models/khata_entry_model.dart';
import 'package:mykhata/data/models/split_participant_model.dart';
import 'package:mykhata/data/repositories/expense_split_repository.dart';
import 'package:mykhata/data/repositories/khata_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
void main() {
  late Directory tempDir;
  late KhataRepository khata;
  late ExpenseSplitRepository splits;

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
    splits = ExpenseSplitRepository();
  });

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<ExpenseSplitModel> makeSplit(String personId, {String? accountId = 'acc', double each = 250.55}) {
    final now = DateTime.now();
    return splits.createSplit(
      split: ExpenseSplitModel(
        id: 's1',
        title: 'Lunch',
        totalAmount: each * 2,
        date: now,
        createdAt: now,
        updatedAt: now,
      ),
      participants: [
        SplitParticipantModel(
          id: '',
          splitId: '',
          isUser: true,
          isPayer: true,
          personName: 'You',
          shareValue: 1,
          allocatedAmount: each,
          createdAt: now,
          updatedAt: now,
        ),
        SplitParticipantModel(
          id: '',
          splitId: '',
          personId: personId,
          personName: 'Rohan',
          shareValue: 1,
          allocatedAmount: each,
          createdAt: now,
          updatedAt: now,
        ),
      ],
      recordInKhataLedger: true,
      accountId: accountId,
    );
  }
  group('khata money is exact in paise', () {
    test('sums, summary and ledger agree to the paisa', () async {
      final person = await khata.createPerson(name: 'Rohan');
      for (var i = 0; i < 10; i++) {
        await khata.addEntry(personId: person.id, type: KhataEntryType.lent, amount: 0.10, date: DateTime.now());
      }
      expect(await count('khata_entries'), 10);
      final summary = await khata.getSummary();
      expect(summary.totalReceivable, 1.0);
      expect(summary.netBalance, 1.0);
      expect(summary.activePeopleCount, 1);
      final ledger = await khata.getLedgerEntries(person.id);
      expect(ledger.first.runningBalance, 1.0);
    });

    test('settlement above the outstanding balance is rejected', () async {
      final person = await khata.createPerson(name: 'Rohan');
      await khata.addEntry(personId: person.id, type: KhataEntryType.lent, amount: 50, date: DateTime.now());
      await expectLater(khata.settlePerson(person.id, amount: 50.01), throwsA(isA<ArgumentError>()));
      await khata.settlePerson(person.id, amount: 50);
      expect(await balancePaise('acc'), 100010, reason: 'no account was linked');
      expect((await khata.getPersonById(person.id))!.isSettled, isTrue);
    });

    test('split history returns rupees', () async {
      final person = await khata.createPerson(name: 'Rohan');
      await makeSplit(person.id, accountId: null);
      final history = await khata.getPersonSplitsHistory(person.id);
      expect(history.single['allocated_amount'], 250.55);
      expect(history.single['total_amount'], 501.1);
    });
  });
}