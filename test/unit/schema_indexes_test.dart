import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/core/database/database_tables.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _indexName = RegExp(r'INDEX IF NOT EXISTS (\w+)');

Set<String> get _expectedIndexes => {
  for (final sql in DatabaseTables.createIndexes)
    _indexName.firstMatch(sql)!.group(1)!,
};

Future<Set<String>> _indexes(Database db) async => {
  for (final r in await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'",
  ))
    r['name'] as String,
};

/// "table.column TYPE" for every user table column, to compare two schemas.
Future<Set<String>> _columns(Database db) async {
  final out = <String>{};
  final tables = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE '%fts%'",
  );
  for (final t in tables) {
    for (final c in await db.rawQuery('PRAGMA table_info(${t['name']})')) {
      out.add('${t['name']}.${c['name']} ${c['type']}');
    }
  }
  return out;
}

Future<String> _plan(
  Database db,
  String sql, [
  List<Object?> args = const [],
]) async {
  final rows = await db.rawQuery('EXPLAIN QUERY PLAN $sql', args);
  return rows.map((r) => r['detail']).join(' | ');
}

void main() {
  late Directory dir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mykhata_schema_');
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  Future<Database> openFresh() async {
    DatabaseHelper.setCustomDatabasePath(p.join(dir.path, 'fresh.db'));
    return DatabaseHelper.instance.database;
  }

  group('fresh database', () {
    test('has every declared index and none of the removed ones', () async {
      final db = await openFresh();
      final names = await _indexes(db);
      expect(
        names.containsAll(_expectedIndexes),
        isTrue,
        reason: 'missing: ${_expectedIndexes.difference(names)}',
      );
      for (final dropped in DatabaseTables.droppedIndexes) {
        expect(names, isNot(contains(dropped)));
      }
    });

    test('is at the current schema version with foreign keys on', () async {
      final db = await openFresh();
      expect(
        Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')),
        DatabaseHelper.schemaVersion,
      );
      expect(
        Sqflite.firstIntValue(await db.rawQuery('PRAGMA foreign_keys')),
        1,
      );
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test(
      'the hot queries use an index instead of scanning their table',
      () async {
        final db = await openFresh();
        final t = await _plan(
          db,
          'SELECT * FROM transactions WHERE deleted_at IS NULL ORDER BY date DESC, id DESC LIMIT 30',
        );
        expect(t, contains('idx_tx_active_date_id'));
        expect(t, isNot(contains('USE TEMP B-TREE')));

        final byAccount = await _plan(
          db,
          'SELECT * FROM transactions WHERE account_id = ? AND deleted_at IS NULL',
          ['a'],
        );
        expect(
          byAccount,
          anyOf(contains('idx_tx_account'), contains('idx_tx_acc_date')),
        );

        final byCategory = await _plan(
          db,
          'SELECT SUM(amount) FROM transactions WHERE category_id = ? AND deleted_at IS NULL',
          ['c'],
        );
        expect(
          byCategory,
          anyOf(contains('idx_tx_category'), contains('idx_tx_history_cover')),
        );

        final khata = await _plan(
          db,
          'SELECT * FROM khata_entries WHERE person_id = ? ORDER BY date DESC, id DESC',
          ['p'],
        );
        expect(khata, contains('idx_khata_entries_person'));
        expect(khata, isNot(contains('USE TEMP B-TREE')));

        final queue = await _plan(
          db,
          "SELECT * FROM sms_review_queue WHERE status = 'detected' ORDER BY date DESC",
        );
        expect(queue, contains('idx_sms_status'));

        final children = await _plan(
          db,
          'SELECT * FROM transaction_splits WHERE transaction_id = ?',
          ['t'],
        );
        expect(children, contains('idx_tx_splits_tx'));
        final receipts = await _plan(
          db,
          'SELECT * FROM receipts WHERE transaction_id = ?',
          ['t'],
        );
        expect(receipts, contains('idx_receipts_tx'));
      },
    );

    test('only one primary account can exist', () async {
      final db = await openFresh();
      const t = 1700000000000;
      Map<String, Object?> acc(String id, int primary) => {
        'id': id,
        'name': id,
        'current_balance': 0,
        'initial_balance': 0,
        'is_primary': primary,
        'created_at': t,
        'updated_at': t,
      };
      await db.insert('accounts', acc('a', 1));
      await db.insert('accounts', acc('b', 0));
      await expectLater(
        db.insert('accounts', acc('c', 1)),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('tag names are unique ignoring case', () async {
      final db = await openFresh();
      await db.insert('tags', {'id': 't1', 'name': 'Zq Trip'});
      await expectLater(
        db.insert('tags', {'id': 't2', 'name': 'ZQ TRIP'}),
        throwsA(isA<DatabaseException>()),
      );
    });

    test(
      'deleting a transaction cascades to its tags, splits and receipts',
      () async {
        final db = await openFresh();
        const t = 1700000000000;
        await db.insert('accounts', {
          'id': 'a',
          'name': 'A',
          'current_balance': 0,
          'initial_balance': 0,
          'created_at': t,
          'updated_at': t,
        });
        await db.insert('categories', {
          'id': 'c',
          'name': 'C',
          'icon': 'i',
          'color': 1,
          'type': 'expense',
          'created_at': t,
        });
        await db.insert('tags', {'id': 'tg', 'name': 'Zq cascade'});
        await db.insert('transactions', {
          'id': 'x',
          'type': 'expense',
          'amount': 100,
          'description': 'd',
          'category_id': 'c',
          'payment_method': 'UPI',
          'account_id': 'a',
          'date': t,
          'created_at': t,
          'updated_at': t,
        });
        await db.insert('transaction_tags', {
          'transaction_id': 'x',
          'tag_id': 'tg',
        });
        await db.insert('transaction_splits', {
          'id': 's',
          'transaction_id': 'x',
          'category_id': 'c',
          'amount': 100,
        });
        await db.insert('receipts', {
          'id': 'r',
          'transaction_id': 'x',
          'file_path': 'receipts/r.jpg',
          'thumbnail_path': 'receipts/thumbnails/thumb_r.jpg',
          'created_at': t,
        });
        await db.delete('transactions', where: 'id = ?', whereArgs: ['x']);
        for (final table in [
          'transaction_tags',
          'transaction_splits',
          'receipts',
        ]) {
          expect(
            Sqflite.firstIntValue(
              await db.rawQuery('SELECT COUNT(*) FROM $table'),
            ),
            0,
            reason: table,
          );
        }
      },
    );
  });

  group('upgrade from v6', () {
    // v6 stored money as REAL, had no split_id, and carried the two indexes
    // that v7 later removed.
    String v6(String ddl) {
      final real = ddl.replaceAllMapped(
        RegExp(
          r'\b(amount|current_balance|initial_balance|previous_balance|new_balance|adjustment_amount|total_amount|allocated_amount) INTEGER',
        ),
        (m) => '${m[1]} REAL',
      );
      // Only khata_entries gained split_id in v8; split_participants always had it.
      if (!ddl.contains('khata_entries (')) return real;
      return real
          .replaceFirst(RegExp(r'\s*split_id TEXT,'), '')
          .replaceFirst(RegExp(r',\s*FOREIGN KEY \(split_id\)[^\n]*'), '');
    }

    Future<String> createV6() async {
      final path = p.join(dir.path, AppConstants.dbFileName);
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
        await db.execute(v6(ddl));
      }
      await db.execute(
        'CREATE INDEX idx_tx_deleted ON transactions(deleted_at)',
      );
      await db.execute(
        'CREATE INDEX idx_cat_rules_kw ON category_rules(keyword)',
      );
      const t = 1700000000000;
      await db.insert('accounts', {
        'id': 'a',
        'name': 'A',
        'current_balance': 880.5,
        'initial_balance': 1000.0,
        'created_at': t,
        'updated_at': t,
      });
      await db.insert('categories', {
        'id': 'c',
        'name': 'C',
        'icon': 'i',
        'color': 1,
        'type': 'expense',
        'created_at': t,
      });
      await db.insert('transactions', {
        'id': 'x',
        'type': 'expense',
        'amount': 119.5,
        'description': 'Lunch',
        'category_id': 'c',
        'payment_method': 'UPI',
        'account_id': 'a',
        'date': t,
        'created_at': t,
        'updated_at': t,
      });
      await db.execute('PRAGMA user_version = 6');
      await db.close();
      return path;
    }

    test(
      'adds the new indexes, drops the redundant two and keeps every row',
      () async {
        final path = await createV6();
        DatabaseHelper.setCustomDatabasePath(path);
        final db = await DatabaseHelper.instance.database;

        final names = await _indexes(db);
        expect(
          names.containsAll(_expectedIndexes),
          isTrue,
          reason: 'missing: ${_expectedIndexes.difference(names)}',
        );
        for (final dropped in DatabaseTables.droppedIndexes) {
          expect(names, isNot(contains(dropped)));
        }
        final tx = (await db.query('transactions')).single;
        expect((tx['id'], tx['amount']), ('x', 11950));
        expect((await db.query('accounts')).single['current_balance'], 88050);
      },
    );

    test('the upgraded schema has the same tables, columns and indexes as a new install', () async {
      final path = await createV6();
      DatabaseHelper.setCustomDatabasePath(path);
      final upgraded = await DatabaseHelper.instance.database;
      final upgradedColumns = await _columns(upgraded);
      final upgradedIndexes = await _indexes(upgraded);
      await DatabaseHelper.instance.close();

      DatabaseHelper.setCustomDatabasePath(p.join(dir.path, 'fresh.db'));
      final fresh = await DatabaseHelper.instance.database;

      expect(upgradedColumns, await _columns(fresh));
      expect(upgradedIndexes, await _indexes(fresh));
    });
  });
}
