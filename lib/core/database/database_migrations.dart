import 'package:sqflite/sqflite.dart';

import '../utils/receipt_paths.dart';
import 'database_tables.dart';

class DatabaseMigrations {
  /// Runs while the database is being opened, so it must not call
  /// [AppLogger] (which writes to this same database and would wait for the
  /// open to finish). Every step is safe to run twice.
  static Future<void> migrate(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    // v2: primary account.
    if (oldVersion < 2) {
      final columns = await db.rawQuery('PRAGMA table_info(accounts)');
      final hasColumn = columns.any((c) => c['name'] == 'is_primary');
      if (!hasColumn) {
        await db.execute(
          'ALTER TABLE accounts ADD COLUMN is_primary INTEGER NOT NULL DEFAULT 0',
        );
      }
      await db.execute(DatabaseTables.createPrimaryAccountIndex);
    }

    // v3: transaction splits.
    if (oldVersion < 3) {
      await db.execute(
        DatabaseTables.createTransactionSplitsTable.replaceFirst(
          'CREATE TABLE',
          'CREATE TABLE IF NOT EXISTS',
        ),
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_tx_splits_tx ON transaction_splits(transaction_id);',
      );
    }

    // v4: structured diagnostic logs (category, error, stack trace).
    if (oldVersion < 4) {
      final columns = await db.rawQuery('PRAGMA table_info(app_logs)');
      if (columns.isEmpty) {
        await db.execute(DatabaseTables.createAppLogsTable);
      } else {
        final names = {for (final c in columns) c['name']};
        if (!names.contains('category')) {
          await db.execute(
            "ALTER TABLE app_logs ADD COLUMN category TEXT NOT NULL DEFAULT 'app'",
          );
          // Rows from before this version were free text that could include
          // transaction descriptions, amounts and account names. They were
          // never visible in the app, and must not surface in Logs or in an
          // exported log file, so they are discarded once, here.
          await db.delete('app_logs');
        }
        if (!names.contains('error')) {
          await db.execute('ALTER TABLE app_logs ADD COLUMN error TEXT');
        }
        if (!names.contains('stack_trace')) {
          await db.execute('ALTER TABLE app_logs ADD COLUMN stack_trace TEXT');
        }
      }
      for (final sql in DatabaseTables.createAppLogIndexes) {
        await db.execute(sql);
      }
    }

    // v5: Khata people and ledger entries.
    if (oldVersion < 5) {
      await db.execute(DatabaseTables.createKhataPeopleTable);
      await db.execute(DatabaseTables.createKhataEntriesTable);
      for (final sql in DatabaseTables.createKhataIndexes) {
        await db.execute(sql);
      }
    }

    // v6: Groups, Group Members, Expense Splits, Split Participants, Contact references.
    if (oldVersion < 6) {
      final columns = await db.rawQuery('PRAGMA table_info(khata_people)');
      final names = {for (final c in columns) c['name']};
      if (!names.contains('contact_id')) {
        await db.execute('ALTER TABLE khata_people ADD COLUMN contact_id TEXT');
      }
      if (!names.contains('lookup_key')) {
        await db.execute('ALTER TABLE khata_people ADD COLUMN lookup_key TEXT');
      }
      if (!names.contains('source')) {
        await db.execute(
          "ALTER TABLE khata_people ADD COLUMN source TEXT NOT NULL DEFAULT 'manual'",
        );
      }

      await db.execute(DatabaseTables.createExpenseGroupsTable);
      await db.execute(DatabaseTables.createGroupMembersTable);
      await db.execute(DatabaseTables.createExpenseSplitsTable);
      await db.execute(DatabaseTables.createSplitParticipantsTable);
      for (final sql in DatabaseTables.createExpenseGroupAndSplitIndexes) {
        await db.execute(sql);
      }
    }

    // v7: indexes only. Upgrades never re-ran the index list, so every index
    // is (re)created here (all IF NOT EXISTS), and two redundant ones go.
    // No table or row changes.
    if (oldVersion < 7 && newVersion >= 7) {
      for (final sql in DatabaseTables.createIndexes) {
        // An index only speeds up queries. If a very old database lacks a
        // column one of them needs, opening must still succeed.
        try {
          await db.execute(sql);
        } on DatabaseException catch (_) {}
      }
      for (final name in DatabaseTables.droppedIndexes) {
        await db.execute('DROP INDEX IF EXISTS $name');
      }
    }

    // v8: money as integer paise, portable receipt paths,
    // khata_entries.split_id, FTS table and triggers present and in sync.
    if (oldVersion < 8 && newVersion >= 8) {
      await _migrateToV8(db);
    }

    // v9: tiffin tracker tables and indexes. Touches no existing table.
    if (oldVersion < 9 && newVersion >= 9) {
      for (final ddl in DatabaseTables.createTiffinTables) {
        await db.execute(ddl);
      }
      for (final sql in DatabaseTables.createTiffinIndexes) {
        await db.execute(sql);
      }
    }
  }

  /// Rebuilds every money table with INTEGER paise columns (SQLite's
  /// documented table rebuild: create new, copy, drop old, rename). Runs in
  /// the open transaction, so any failure rolls the whole upgrade back.
  ///
  /// Needs `PRAGMA foreign_keys` OFF (set by DatabaseHelper before the open
  /// transaction): with it ON, dropping a parent table deletes child rows.
  static Future<void> _migrateToV8(Database db) async {
    final fk = await db.rawQuery('PRAGMA foreign_keys');
    if (fk.isNotEmpty && ((fk.first.values.first as num?) ?? 0) != 0) {
      throw StateError(
        'The v8 migration needs foreign_keys OFF; dropping a parent table '
        'would cascade deletes.',
      );
    }
    // Violations already in the data (for example a restored file) must not
    // block the upgrade; the rebuild must not add any.
    final violationsBefore = (await db.rawQuery('PRAGMA foreign_key_check'))
        .length;

    for (final entry in DatabaseTables.moneyTables.entries) {
      await _rebuildMoneyTable(
        db,
        entry.key,
        entry.value.ddl,
        entry.value.moneyColumns,
      );
    }

    final hasReceipts = (await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'receipts'",
    )).isNotEmpty;
    final receipts = hasReceipts
        ? await db.query(
            'receipts',
            columns: ['id', 'file_path', 'thumbnail_path'],
          )
        : const <Map<String, Object?>>[];
    for (final row in receipts) {
      final file = row['file_path'] as String;
      final thumb = row['thumbnail_path'] as String;
      final storedFile = ReceiptPaths.toStored(file);
      final storedThumb = ReceiptPaths.toStored(thumb);
      if (storedFile != file || storedThumb != thumb) {
        await db.update(
          'receipts',
          {'file_path': storedFile, 'thumbnail_path': storedThumb},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    }

    // Dropping `transactions` dropped its FTS triggers. Older databases may
    // never have had the FTS table (its creation failure was swallowed).
    await createAndRebuildFts(db);

    // Dropped tables took their indexes with them.
    for (final sql in DatabaseTables.createIndexes) {
      try {
        await db.execute(sql);
      } on DatabaseException catch (_) {}
    }

    final violationsAfter = (await db.rawQuery('PRAGMA foreign_key_check'))
        .length;
    if (violationsAfter > violationsBefore) {
      throw StateError(
        'v8 migration: foreign key violations went from $violationsBefore '
        'to $violationsAfter',
      );
    }
  }

  /// Creates the FTS table and its triggers when missing and refills the
  /// index from `transactions`. Returns false when this SQLite build has no
  /// FTS5; search then uses LIKE only.
  static Future<bool> createAndRebuildFts(DatabaseExecutor db) async {
    try {
      // The table first: a trigger that names a missing table would make
      // every transaction insert fail.
      for (final sql in DatabaseTables.ftsStatements) {
        await db.execute(sql);
      }
      for (final sql in DatabaseTables.rebuildFtsStatements) {
        await db.execute(sql);
      }
      return true;
    } on DatabaseException catch (_) {
      return false;
    }
  }

  static Future<void> _rebuildMoneyTable(
    Database db,
    String table,
    String ddl,
    List<String> moneyColumns,
  ) async {
    final oldColumns = [
      for (final c in await db.rawQuery('PRAGMA table_info($table)'))
        c['name'] as String,
    ];
    // A table this database never had is left out, as before.
    if (oldColumns.isEmpty) return;

    final temp = '${table}_v8';
    await db.execute('DROP TABLE IF EXISTS $temp');
    await db.execute(
      ddl.replaceFirst(
        RegExp('CREATE TABLE (IF NOT EXISTS )?$table\\s*\\('),
        'CREATE TABLE $temp (',
      ),
    );
    final newColumns = [
      for (final c in await db.rawQuery('PRAGMA table_info($temp)'))
        c['name'] as String,
    ];
    final columns = [
      for (final c in newColumns)
        if (oldColumns.contains(c)) c,
    ];
    final money = [
      for (final c in moneyColumns)
        if (columns.contains(c)) c,
    ];
    final select = [
      for (final c in columns)
        money.contains(c) ? 'CAST(ROUND($c * 100) AS INTEGER)' : c,
    ];
    // rowid is kept so row order on disk and any rowid reference stay as is.
    await db.execute(
      'INSERT INTO $temp (rowid, ${columns.join(', ')}) '
      'SELECT rowid, ${select.join(', ')} FROM $table',
    );

    final sums = [for (final c in money) 'COALESCE(SUM($c), 0) AS $c'];
    final sumSql = ['COUNT(*) AS n', ...sums].join(', ');
    final before = (await db.rawQuery('SELECT $sumSql FROM $table')).first;
    final after = (await db.rawQuery('SELECT $sumSql FROM $temp')).first;
    final rows = (before['n'] as num).toInt();
    if ((after['n'] as num).toInt() != rows) {
      throw StateError('v8 migration: row count changed in $table');
    }
    for (final c in money) {
      final expected = (before[c] as num) * 100;
      final actual = after[c] as num;
      // Each row rounds to the nearest paisa, so the totals may differ by
      // at most half a paisa per row.
      if ((expected - actual).abs() > rows) {
        throw StateError('v8 migration: total of $table.$c changed');
      }
    }

    await db.execute('DROP TABLE $table');
    await db.execute('ALTER TABLE $temp RENAME TO $table');
  }
}
