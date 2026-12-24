@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/account_model.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

TransactionModel _tx(String id, String description, {String? note}) {
  final t = DateTime(2026, 1, 15);
  return TransactionModel(
    id: id,
    type: 'expense',
    amount: 20,
    description: description,
    note: note,
    paymentMethod: 'UPI',
    accountId: 'acc',
    date: t,
    createdAt: t,
    updatedAt: t,
  );
}

void main() {
  late Directory dir;
  final repo = TransactionRepository();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dir = await Directory.systemTemp.createTemp('mykhata_lane0_fts_');
    DatabaseHelper.setCustomDatabasePath(p.join(dir.path, 'fts.db'));
    final db = await DatabaseHelper.instance.database;
    final now = DateTime(2026, 1, 1);
    await db.insert(
      'accounts',
      AccountModel(
        id: 'acc',
        name: 'SBI',
        currentBalance: 1000,
        initialBalance: 1000,
        createdAt: now,
        updatedAt: now,
      ).toMap(),
    );
  });

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  Future<List<String>> ftsIds(String match) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      'SELECT id FROM transactions_fts WHERE transactions_fts MATCH ? '
      'ORDER BY id',
      [match],
    );
    return [for (final r in rows) r['id'] as String];
  }

  test('index stays in sync and search uses word prefixes', () async {
    if (!await DatabaseHelper.instance.rebuildSearchIndex()) {
      markTestSkipped('This SQLite build has no FTS5');
      return;
    }

    await repo.createTransaction(_tx('t1', 'Chai at tapri', note: 'morning'));
    await repo.createTransaction(_tx('t2', 'Groceries'));
    expect(await ftsIds('"tap"*'), ['t1']);

    // Words in another order: no LIKE term matches, the FTS term does.
    final found = await repo.getTransactionsPaged(searchQuery: 'tapri chai');
    expect(found.map((t) => t.id), ['t1']);
    // Plain substring search still works as before.
    final like = await repo.getTransactionsPaged(searchQuery: 'ocer');
    expect(like.map((t) => t.id), ['t2']);

    // Update trigger.
    await repo.updateTransaction(_tx('t2', 'Vegetables'));
    expect(await ftsIds('"groceries"'), isEmpty);
    expect(await ftsIds('"veg"*'), ['t2']);

    // Soft delete keeps the row indexed but search skips deleted rows.
    await repo.softDeleteTransaction('t1');
    expect(await ftsIds('"chai"'), ['t1']);
    expect(await repo.getTransactionsPaged(searchQuery: 'tapri chai'), isEmpty);

    // Delete trigger.
    await repo.permanentlyDeleteTransaction('t1');
    expect(await ftsIds('"chai"'), isEmpty);
  });

  test('rebuild is idempotent and matches the transactions table', () async {
    final db = await DatabaseHelper.instance.database;
    if (!await DatabaseHelper.instance.rebuildSearchIndex()) {
      markTestSkipped('This SQLite build has no FTS5');
      return;
    }
    // Drift the index on purpose, then rebuild twice.
    await db.execute('DELETE FROM transactions_fts');
    expect(await DatabaseHelper.instance.rebuildSearchIndex(), isTrue);
    expect(await DatabaseHelper.instance.rebuildSearchIndex(), isTrue);

    final tx = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM transactions'),
    );
    final fts = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM transactions_fts'),
    );
    expect(fts, tx);
    expect(tx, greaterThan(0));
  });
}
