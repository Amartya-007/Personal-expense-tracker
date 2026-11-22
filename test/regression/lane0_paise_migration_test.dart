@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/core/database/database_tables.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The v7 schema: the current DDL with REAL money columns and without
/// `khata_entries.split_id`.
String _v7(String ddl) {
  final real = ddl.replaceAllMapped(
    RegExp(
      r'\b(amount|current_balance|initial_balance|previous_balance|'
      r'new_balance|adjustment_amount|total_amount|allocated_amount) INTEGER',
    ),
    (m) => '${m[1]} REAL',
  );
  // Only khata_entries gained split_id in v8; split_participants always had it.
  if (!ddl.contains('khata_entries (')) return real;
  return real
      .replaceFirst(RegExp(r'\s*split_id TEXT,'), '')
      .replaceFirst(RegExp(r',\s*FOREIGN KEY \(split_id\)[^\n]*'), '');
}

const _children = [
  'transaction_tags',
  'transaction_splits',
  'receipts',
  'khata_entries',
  'split_participants',
];

const _allTables = [
  'accounts',
  'categories',
  'tags',
  'transactions',
  'transaction_tags',
  'transaction_splits',
  'receipts',
  'budgets',
  'recurring_payments',
  'sms_review_queue',
  'balance_adjustments',
  'khata_people',
  'khata_entries',
  'expense_splits',
  'split_participants',
];

Future<void> _createV7(String path) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(singleInstance: false),
  );
  for (final ddl in [
    DatabaseTables.createAccountsTable,
    DatabaseTables.createCategoriesTable,
    DatabaseTables.createCategoryRulesTable,
    DatabaseTables.createTagsTable,
    DatabaseTables.createTransactionsTable,
    DatabaseTables.createTransactionTagsTable,
    DatabaseTables.createTransactionSplitsTable,
    DatabaseTables.createReceiptsTable,
    DatabaseTables.createBudgetsTable,
    DatabaseTables.createRecurringPaymentsTable,
    DatabaseTables.createSmsReviewQueueTable,
    DatabaseTables.createBalanceAdjustmentsTable,
    DatabaseTables.createAppLogsTable,
    DatabaseTables.createKhataPeopleTable,
    DatabaseTables.createKhataEntriesTable,
    DatabaseTables.createExpenseGroupsTable,
    DatabaseTables.createGroupMembersTable,
    DatabaseTables.createExpenseSplitsTable,
    DatabaseTables.createSplitParticipantsTable,
  ]) {
    await db.execute(_v7(ddl));
  }

  const t = 1767225600000; // 2026-01-01
  await db.insert('accounts', {
    'id': 'acc',
    'name': 'SBI',
    'current_balance': 1234.56,
    'initial_balance': 1000.10,
    'created_at': t,
    'updated_at': t,
  });
  await db.insert('accounts', {
    'id': 'acc2',
    'name': 'Wallet',
    'current_balance': 0.30,
    'initial_balance': 0.0,
    'created_at': t,
    'updated_at': t,
  });
  await db.insert('categories', {
    'id': 'cat',
    'name': 'Food',
    'icon': 'x',
    'color': 1,
    'type': 'expense',
    'created_at': t,
  });
  await db.insert('tags', {'id': 'tag', 'name': 'Tea'});
  for (final (id, amount) in [('t1', 99.99), ('t2', 0.10), ('t3', 1499.0)]) {
    await db.insert('transactions', {
      'id': id,
      'type': 'expense',
      'amount': amount,
      'description': 'Chai at tapri $id',
      'category_id': 'cat',
      'payment_method': 'UPI',
      'account_id': 'acc',
      'date': t,
      'created_at': t,
      'updated_at': t,
    });
  }
  await db.insert('transaction_tags', {
    'transaction_id': 't1',
    'tag_id': 'tag',
  });
  await db.insert('transaction_splits', {
    'id': 's1',
    'transaction_id': 't1',
    'category_id': 'cat',
    'amount': 49.99,
  });
  await db.insert('receipts', {
    'id': 'r1',
    'transaction_id': 't1',
    'file_path': '/data/user/0/com.MyKhata.mykhata/app_flutter/receipts/r1.jpg',
    'thumbnail_path': '/data/user/0/com.MyKhata.mykhata/app_flutter/receipts/thumbnails/thumb_r1.jpg',
    'created_at': t,
  });
  await db.insert('budgets', {
    'id': 'b1',
    'category_id': 'cat',
    'period': 'monthly',
    'amount': 5000.25,
    'start_date': t,
    'end_date': t,
    'created_at': t,
  });
  await db.insert('recurring_payments', {
    'id': 'rp1',
    'name': 'Rent',
    'amount': 9000.5,
    'category_id': 'cat',
    'account_id': 'acc',
    'payment_method': 'UPI',
    'frequency': 'monthly',
    'next_due_date': t,
    'created_at': t,
  });
  await db.insert('sms_review_queue', {
    'id': 'sms1',
    'raw_sms': 'Rs 12.34 debited',
    'sender': 'AX-HDFCBK',
    'amount': 12.34,
    'direction': 'debit',
    'date': t,
    'created_at': t,
  });
  await db.insert('balance_adjustments', {
    'id': 'adj1',
    'account_id': 'acc',
    'previous_balance': 1000.1,
    'new_balance': 1234.56,
    'adjustment_amount': 234.46,
    'created_at': t,
  });
  await db.insert('khata_people', {
    'id': 'kp1',
    'name': 'Ravi',
    'created_at': t,
    'updated_at': t,
  });
  await db.insert('khata_entries', {
    'id': 'ke1',
    'person_id': 'kp1',
    'type': 'lent',
    'amount': 350.75,
    'sign': 1,
    'date': t,
    'account_id': 'acc',
    'created_at': t,
    'updated_at': t,
  });
  await db.insert('expense_splits', {
    'id': 'es1',
    'title': 'Dinner',
    'total_amount': 100.0,
    'split_mode': 'equal',
    'date': t,
    'transaction_id': 't1',
    'created_at': t,
    'updated_at': t,
  });
  for (final (id, share) in [('sp1', 33.34), ('sp2', 33.33), ('sp3', 33.33)]) {
    await db.insert('split_participants', {
      'id': id,
      'split_id': 'es1',
      'person_id': 'kp1',
      'person_name': 'Ravi',
      'share_value': 33.3333,
      'allocated_amount': share,
      'created_at': t,
      'updated_at': t,
    });
  }
  await db.execute('PRAGMA user_version = 7');
  await db.close();
}

void main() {
  late Directory dir;
  late String path;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mykhata_lane0_paise_');
    path = p.join(dir.path, AppConstants.dbFileName);
    await _createV7(path);
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('v7 rupee rows migrate to integer paise with nothing lost', () async {
    final raw = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final countsBefore = {
      for (final table in _allTables)
        table: Sqflite.firstIntValue(
          await raw.rawQuery('SELECT COUNT(*) FROM $table'),
        ),
    };
    await raw.close();

    DatabaseHelper.setCustomDatabasePath(path);
    final db = await DatabaseHelper.instance.database;

    expect(
      Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')),
      DatabaseHelper.schemaVersion,
    );
    expect(
      Sqflite.firstIntValue(await db.rawQuery('PRAGMA foreign_keys')),
      1,
      reason: 'foreign keys are on again after the rebuild',
    );
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

    for (final table in _allTables) {
      expect(
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $table')),
        countsBefore[table],
        reason: 'row count of $table',
      );
    }
    for (final table in _children) {
      expect(countsBefore[table], greaterThan(0), reason: table);
    }

    Future<List<Object?>> col(String sql) async => [
      for (final r in await db.rawQuery(sql)) r.values.first,
    ];

    expect(await col('SELECT current_balance FROM accounts ORDER BY id'), [
      123456,
      30,
    ]);
    expect(await col('SELECT initial_balance FROM accounts ORDER BY id'), [
      100010,
      0,
    ]);
    expect(await col('SELECT amount FROM transactions ORDER BY id'), [
      9999,
      10,
      149900,
    ]);
    expect(await col('SELECT amount FROM transaction_splits'), [4999]);
    expect(await col('SELECT amount FROM budgets'), [500025]);
    expect(await col('SELECT amount FROM recurring_payments'), [900050]);
    expect(await col('SELECT amount FROM sms_review_queue'), [1234]);
    expect(
      (await db.query('balance_adjustments')).first,
      containsPair('adjustment_amount', 23446),
    );
    expect(await col('SELECT amount FROM khata_entries'), [35075]);
    expect(await col('SELECT total_amount FROM expense_splits'), [10000]);
    expect(
      await col('SELECT allocated_amount FROM split_participants ORDER BY id'),
      [3334, 3333, 3333],
    );
    // A percentage or share count, not money: unchanged.
    expect(await col('SELECT share_value FROM split_participants LIMIT 1'), [
      33.3333,
    ]);
    expect(await col("SELECT typeof(current_balance) FROM accounts LIMIT 1"), [
      'integer',
    ]);

    final khataColumns = await col(
      "SELECT name FROM pragma_table_info('khata_entries')",
    );
    expect(khataColumns, contains('split_id'));

    final receipt = (await db.query('receipts')).first;
    expect(receipt['file_path'], 'receipts/r1.jpg');
    expect(receipt['thumbnail_path'], 'receipts/thumbnails/thumb_r1.jpg');

    // Rupee values at the model boundary are exact.
    final account = await AccountRepository().getAccountById('acc');
    expect(account!.currentBalance, 1234.56);

    final copies = dir
        .listSync()
        .map((f) => p.basename(f.path))
        .where((n) => n.startsWith('mykhata_pre_v8_') && n.endsWith('.db'));
    expect(copies, hasLength(1), reason: 'a pre-migration copy is kept');
  });

  test('the migrated database has the FTS table filled', () async {
    DatabaseHelper.setCustomDatabasePath(path);
    final db = await DatabaseHelper.instance.database;
    final fts = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE name = 'transactions_fts'",
    );
    if (fts.isEmpty) {
      markTestSkipped('This SQLite build has no FTS5');
      return;
    }
    expect(
      Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM transactions_fts'),
      ),
      3,
    );
  });
}
