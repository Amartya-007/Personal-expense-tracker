import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/core/utils/money.dart';
import 'package:mykhata/data/models/account_model.dart';
import 'package:mykhata/data/models/expense_split_model.dart';
// import 'package:mykhata/data/models/khata_entry_model.dart';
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
  group('split ledger entries keep account balances consistent', () {
    test('create moves the balance, edit rewrites it, delete restores it', () async {
      final person = await khata.createPerson(name: 'Rohan');
      final start = await balancePaise('acc');

      await makeSplit(person.id);
      expect(await balancePaise('acc'), start - Money.toPaise(250.55));
      var entries = await khata.getLedgerEntries(person.id);
      expect(entries.single.entry.splitId, 's1');

      final fetched = (await splits.getSplitById('s1'))!;
      await splits.updateSplit(
        split: fetched.copyWith(totalAmount: 600),
        participants: [
          fetched.participants[0].copyWith(allocatedAmount: 300),
          fetched.participants[1].copyWith(allocatedAmount: 300),
        ],
      );
      expect(await balancePaise('acc'), start - 30000);
      entries = await khata.getLedgerEntries(person.id);
      expect(entries.single.entry.amount, 300);

      await splits.deleteSplit('s1');
      expect(await balancePaise('acc'), start);
      expect(await count('khata_entries'), 0);
    });

    test('settling a participant adds a capped settlement; unsettling removes it', () async {
      final person = await khata.createPerson(name: 'Rohan');
      final start = await balancePaise('acc');
      final created = await makeSplit(person.id);
      final participant = created.participants.firstWhere((x) => x.personId == person.id);

      await splits.setParticipantSettled(participant.id, true);
      expect((await khata.getPersonById(person.id))!.netBalance, 0);
      expect(await balancePaise('acc'), start);

      await splits.setParticipantSettled(participant.id, false);
      expect(await count('khata_entries'), 1);
      expect(await balancePaise('acc'), start - Money.toPaise(250.55));
    });

    test('a failure part way rolls the whole split back', () async {
      final person = await khata.createPerson(name: 'Rohan');
      final start = await balancePaise('acc');
      await expectLater(makeSplit(person.id, accountId: 'missing'), throwsA(anything));
      expect(await balancePaise('acc'), start);
      expect(await count('expense_splits'), 0);
      expect(await count('split_participants'), 0);
      expect(await count('khata_entries'), 0);
    });
  });
}