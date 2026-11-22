import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/core/database/database_tables.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Database, Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _t = 1767225600000;

final _tiffinTables = [
  'tiffin_providers',
  'tiffin_periods',
  'tiffin_schedule_versions',
  'tiffin_meal_slots',
  'tiffin_meal_entries',
  'tiffin_credit_ledger',
  'tiffin_bulk_operations',
  'tiffin_bulk_changes',
];

final _tiffinIndexes = [
  for (final sql in DatabaseTables.createTiffinIndexes)
    RegExp(r'INDEX IF NOT EXISTS (\w+)').firstMatch(sql)!.group(1)!,
];

/// A v8 database: the current non-tiffin schema, with data.
Future<void> _createV8(String path) async {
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
    await db.execute(ddl);
  }
  await db.insert('accounts', {
    'id': 'acc',
    'name': 'SBI',
    'current_balance': 123456,
    'initial_balance': 100010,
    'created_at': _t,
    'updated_at': _t,
  });
  await db.insert('categories', {
    'id': 'cat',
    'name': 'Food',
    'icon': 'x',
    'color': 1,
    'type': 'expense',
    'created_at': _t,
  });
  await db.insert('transactions', {
    'id': 't1',
    'type': 'expense',
    'amount': 9999,
    'description': 'Chai',
    'category_id': 'cat',
    'payment_method': 'UPI',
    'account_id': 'acc',
    'date': _t,
    'created_at': _t,
    'updated_at': _t,
  });
  await db.insert('khata_people', {
    'id': 'kp1',
    'name': 'Ravi',
    'created_at': _t,
    'updated_at': _t,
  });
  await db.insert('khata_entries', {
    'id': 'ke1',
    'person_id': 'kp1',
    'type': 'lent',
    'amount': 35075,
    'sign': 1,
    'date': _t,
    'account_id': 'acc',
    'created_at': _t,
    'updated_at': _t,
  });
  await db.execute('PRAGMA user_version = 8');
  await db.close();
}

const _oldTables = [
  'accounts',
  'categories',
  'transactions',
  'khata_people',
  'khata_entries',
];

Future<Map<String, List<Map<String, Object?>>>> _snapshot(Database db) async =>
    {
      for (final t in _oldTables)
        t: [
          for (final r in await db.rawQuery('SELECT * FROM $t ORDER BY id'))
            Map.of(r),
        ],
    };

Future<Set<String>> _names(Database db, String type) async => {
  for (final r in await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = ? AND name LIKE '%tiffin_%'",
    [type],
  ))
    r['name'] as String,
};

Future<void> _expectTiffinSchema(Database db) async {
  expect(await _names(db, 'table'), containsAll(_tiffinTables));
  expect(await _names(db, 'index'), containsAll(_tiffinIndexes));
  expect(Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')), 9);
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
    dir = await Directory.systemTemp.createTemp('mykhata_tiffin_schema_');
    path = p.join(dir.path, AppConstants.dbFileName);
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('v8 database upgrades to v9 with old rows unchanged', () async {
    await _createV8(path);
    final raw = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final before = await _snapshot(raw);
    await raw.close();

    DatabaseHelper.setCustomDatabasePath(path);
    final db = await DatabaseHelper.instance.database;

    await _expectTiffinSchema(db);
    expect(await _snapshot(db), before);
    expect(before['khata_entries'], isNotEmpty);
  });

  test('fresh database has the same tiffin tables and indexes', () async {
    DatabaseHelper.setCustomDatabasePath(path);
    final db = await DatabaseHelper.instance.database;
    await _expectTiffinSchema(db);
  });

  group('constraints', () {
    late Database db;

    setUp(() async {
      DatabaseHelper.setCustomDatabasePath(path);
      db = await DatabaseHelper.instance.database;
      await db.insert('tiffin_providers', {
        'id': 'p1',
        'name': 'Maa Tiffin',
        'created_at': _t,
        'updated_at': _t,
      });
      await db.insert('tiffin_periods', {
        'id': 'per1',
        'provider_id': 'p1',
        'start_date': '2026-01-01',
        'end_date': '2026-01-31',
        'allocation': 30,
        'policy_type': 'carry_all',
        'created_at': _t,
        'updated_at': _t,
      });
    });

    Map<String, Object?> entry(
      String id, {
      String status = 'pending',
      int? actual,
    }) => {
      'id': id,
      'provider_id': 'p1',
      'period_id': 'per1',
      'entry_date': '2026-01-05',
      'slot_name': 'Lunch',
      'slot_key': 'lunch',
      'scheduled_minutes': 780,
      'status': status,
      'actual_minutes': actual,
      'status_changed_at': _t,
      'created_at': _t,
      'updated_at': _t,
    };

    test('duplicate provider/date/slot entry is rejected', () async {
      await db.insert('tiffin_meal_entries', entry('e1'));
      expect(
        () => db.insert('tiffin_meal_entries', entry('e2')),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('actual_minutes on a non-taken row is rejected', () async {
      expect(
        () => db.insert('tiffin_meal_entries', entry('e1', actual: 700)),
        throwsA(isA<DatabaseException>()),
      );
      await db.insert(
        'tiffin_meal_entries',
        entry('e2', status: 'taken', actual: 700),
      );
    });

    test('a consume row of -2 is rejected', () async {
      Map<String, Object?> row(String id, int amount) => {
        'id': id,
        'provider_id': 'p1',
        'period_id': 'per1',
        'entry_type': 'consume',
        'amount': amount,
        'ledger_date': '2026-01-05',
        'created_at': _t,
      };
      await db.insert('tiffin_credit_ledger', row('l1', -1));
      expect(
        () => db.insert('tiffin_credit_ledger', row('l2', -2)),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('a minutes value of 1440 is rejected', () async {
      final bad = entry('e1', status: 'taken', actual: 1440);
      expect(
        () => db.insert('tiffin_meal_entries', bad),
        throwsA(isA<DatabaseException>()),
      );
      expect(
        () => db.insert('tiffin_meal_entries', {
          ...entry('e2'),
          'scheduled_minutes': 1440,
        }),
        throwsA(isA<DatabaseException>()),
      );
    });
  });
}
