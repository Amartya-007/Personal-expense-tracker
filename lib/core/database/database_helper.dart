import 'dart:async';
import 'dart:io';

import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../constants/app_constants.dart';
import '../constants/default_categories.dart';
import '../../data/repositories/log_repository.dart';
import '../logging/app_logger.dart';
import '../logging/log_category.dart';
import 'database_migrations.dart';
import 'database_tables.dart';

class DatabaseHelper {
  static final String _dbName = AppConstants.dbFileName;

  /// Current schema version. Restore and reset compare backups against it.
  static const int schemaVersion = 9;
  static const int _dbVersion = schemaVersion;

  static bool _maintenance = false;
  static String? _journalMode;

  /// True while [runMaintenance] is running (restore or reset is replacing the
  /// database file), so background work can skip database access.
  static bool get isMaintenance => _maintenance;

  /// Runs [action] with [isMaintenance] set. The `database` getter does not
  /// wait on the flag, so [action] may close and reopen the database.
  Future<T> runMaintenance<T>(Future<T> Function() action) async {
    _maintenance = true;
    try {
      return await action();
    } finally {
      _maintenance = false;
    }
  }

  // Seed data created on first run. Shared with [deleteAllUserData] so that a
  // reset returns to exactly this state.
  static const List<Map<String, String>> _defaultTags = [
    {'id': 'tag_college', 'name': 'College'},
    {'id': 'tag_personal', 'name': 'Personal'},
    {'id': 'tag_important', 'name': 'Important'},
    {'id': 'tag_travel', 'name': 'Travel'},
    {'id': 'tag_monthly', 'name': 'Monthly'},
    {'id': 'tag_office', 'name': 'Office'},
    {'id': 'tag_family', 'name': 'Family'},
    {'id': 'tag_tea', 'name': 'Tea'},
  ];

  static const List<Map<String, String>> _defaultRules = [
    {'id': 'rule_momos', 'keyword': 'momos', 'category_id': 'cat_food'},
    {'id': 'rule_swiggy', 'keyword': 'swiggy', 'category_id': 'cat_food'},
    {'id': 'rule_zomato', 'keyword': 'zomato', 'category_id': 'cat_food'},
    {'id': 'rule_pizza', 'keyword': 'pizza', 'category_id': 'cat_food'},
    {'id': 'rule_burger', 'keyword': 'burger', 'category_id': 'cat_food'},
    {'id': 'rule_chinese', 'keyword': 'chinese', 'category_id': 'cat_food'},
    {'id': 'rule_pen', 'keyword': 'pen', 'category_id': 'cat_stationery'},
    {
      'id': 'rule_notebook',
      'keyword': 'notebook',
      'category_id': 'cat_stationery',
    },
    {'id': 'rule_books', 'keyword': 'books', 'category_id': 'cat_stationery'},
    {
      'id': 'rule_screenguard',
      'keyword': 'screen guard',
      'category_id': 'cat_electronics',
    },
    {
      'id': 'rule_screenprot',
      'keyword': 'screen protector',
      'category_id': 'cat_electronics',
    },
    {
      'id': 'rule_charger',
      'keyword': 'charger',
      'category_id': 'cat_electronics',
    },
    {
      'id': 'rule_earphones',
      'keyword': 'earphones',
      'category_id': 'cat_electronics',
    },
    {'id': 'rule_recharge', 'keyword': 'recharge', 'category_id': 'cat_bills'},
    {
      'id': 'rule_electricity',
      'keyword': 'electricity',
      'category_id': 'cat_bills',
    },
    {'id': 'rule_uber', 'keyword': 'uber', 'category_id': 'cat_transport'},
    {'id': 'rule_ola', 'keyword': 'ola', 'category_id': 'cat_transport'},
    {'id': 'rule_rapido', 'keyword': 'rapido', 'category_id': 'cat_transport'},
    {'id': 'rule_petrol', 'keyword': 'petrol', 'category_id': 'cat_transport'},
    {'id': 'rule_amazon', 'keyword': 'amazon', 'category_id': 'cat_shopping'},
    {
      'id': 'rule_flipkart',
      'keyword': 'flipkart',
      'category_id': 'cat_shopping',
    },
  ];

  static final DatabaseHelper instance = DatabaseHelper._internal();
  static Database? _database;
  static String? _customDatabasePath;

  DatabaseHelper._internal() {
    // The logger persists into this database. Registered here so every path
    // that touches the database also has working logs.
    AppLogger.sink ??= LogRepository();
  }

  // Report a failing open once only: the logger's own writes retry the open.
  static bool _loggedInitFailure = false;

  /// Allows tests or custom configurations to specify an isolated database path.
  static void setCustomDatabasePath(String? path) {
    if (_database != null && _database!.isOpen) {
      AppLogger.holdWrites();
      _database!.close();
    }
    _database = null;
    _opening = null;
    _downgrade = null;
    _customDatabasePath = path;
  }

  static String? get customDatabasePath => _customDatabasePath;
  String? get activeCustomPath => _customDatabasePath;

  /// Resolves the active SQLite database file path on disk.
  Future<String> getDatabasePath() async =>
      _customDatabasePath ?? await _defaultDatabasePath();

  // Callers that arrive while the database is opening share that one open.
  static Future<Database>? _opening;

  // Set when the file on disk is newer than this app. Opening again would
  // only fail again (and the logger would keep retrying), so it is reported
  // until the path changes or the database is closed.
  static DatabaseDowngradeException? _downgrade;

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    final downgrade = _downgrade;
    if (downgrade != null) throw downgrade;
    return _opening ??= _initDatabase()
        .then((db) {
          _database = db;
          return db;
        })
        .whenComplete(() => _opening = null);
  }

  Future<Database> _initDatabase() async {
    // Log writes would need this database before it is ready; they queue in
    // memory and are written once it is open.
    AppLogger.holdWrites();
    try {
      final path = _customDatabasePath ?? await _defaultDatabasePath();
      final db = await retryWhileLocked(() => _openDatabaseWithPath(path));
      AppLogger.info(
        'Database opened',
        category: LogCategory.database,
        details: 'schema version $_dbVersion, journal mode $_journalMode',
      );
      for (final note in _openNotes) {
        AppLogger.info(note, category: LogCategory.database);
      }
      _openNotes.clear();
      return db;
    } on DatabaseDowngradeException catch (e) {
      _downgrade = e;
      _openNotes.clear();
      AppLogger.error(
        'Database is from a newer app version; not opened, not changed',
        category: LogCategory.database,
        details: 'v${e.foundVersion} found, v${e.supportedVersion} supported',
      );
      rethrow;
    } catch (e, st) {
      _openNotes.clear();
      if (!_loggedInitFailure) {
        _loggedInitFailure = true;
        AppLogger.error(
          'Database initialization failed',
          category: LogCategory.database,
          error: e,
          stackTrace: st,
        );
      }
      rethrow;
    } finally {
      AppLogger.releaseWrites();
    }
  }

  static Future<String> _defaultDatabasePath() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      return join(docsDir.path, _dbName);
    } catch (_) {
      return join(
        Directory.systemTemp.path,
        'mykhata_test_${pid}_${identityHashCode(DatabaseHelper.instance)}.db',
      );
    }
  }

  /// Delays between open attempts while another connection holds a lock.
  static const List<Duration> lockRetryDelays = [
    Duration(milliseconds: 100),
    Duration(milliseconds: 200),
    Duration(milliseconds: 400),
    Duration(milliseconds: 800),
    Duration(milliseconds: 1600),
  ];

  /// True for SQLITE_BUSY (5) and SQLITE_LOCKED (6), including extended codes.
  static bool isLockError(Object error) {
    if (error is! DatabaseException) return false;
    final code = error.getResultCode();
    if (code != null && ((code & 0xff) == 5 || (code & 0xff) == 6)) {
      return true;
    }
    final text = error.toString().toLowerCase();
    return text.contains('database is locked') ||
        text.contains('sqlite_busy') ||
        text.contains('database table is locked');
  }

  /// Runs [action], retrying with [delays] while it fails with a lock error.
  /// After the last retry throws [DatabaseLockedException]. Never deletes or
  /// changes any database file.
  static Future<T> retryWhileLocked<T>(
    Future<T> Function() action, {
    List<Duration> delays = lockRetryDelays,
    bool Function(Object error) isRetryable = isLockError,
  }) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await action();
      } catch (e) {
        if (!isRetryable(e)) rethrow;
        if (attempt >= delays.length) throw DatabaseLockedException(e);
        await Future<void>.delayed(delays[attempt]);
      }
    }
  }

  /// Copies the database file and its `-wal` and `-shm` companions to
  /// `<prefix>_<ms>.db*` in the same folder. Returns the copy's path, or null
  /// when there is no file to copy (in-memory database).
  static Future<String?> copyDatabaseFiles(String path, String prefix) async {
    final main = File(path);
    if (!await main.exists()) return null;
    final target = join(
      dirname(path),
      '${prefix}_${DateTime.now().millisecondsSinceEpoch}.db',
    );
    await main.copy(target);
    for (final suffix in const ['-wal', '-shm']) {
      final companion = File('$path$suffix');
      if (await companion.exists()) await companion.copy('$target$suffix');
    }
    return target;
  }

  // Facts about the last open, logged once the database is usable (the
  // logger cannot write while the database is opening).
  static final List<String> _openNotes = [];

  Future<Database> _openDatabaseWithPath(String path) async {
    return await openDatabase(
      path,
      version: _dbVersion,
      onConfigure: (db) async {
        final stored =
            Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')) ??
            0;
        if (stored > 0 && stored < 8) {
          // The v8 step rebuilds tables. With foreign keys ON, dropping a
          // parent table would delete child rows. Turned back on in onOpen.
          // PRAGMA foreign_keys has no effect inside the upgrade transaction,
          // so it is set here.
          await db.execute('PRAGMA foreign_keys = OFF');
          try {
            final copy = await copyDatabaseFiles(path, 'mykhata_pre_v8');
            if (copy != null) {
              _openNotes.add('pre-v8 copy saved: ${basename(copy)}');
            }
          } catch (e) {
            // The upgrade is one transaction and checks its own results, so
            // it still runs; the failure is logged.
            _openNotes.add('pre-v8 copy failed: $e');
          }
        } else {
          await db.execute('PRAGMA foreign_keys = ON');
        }
        try {
          // Read the mode back: SQLite answers with the mode actually in use.
          final rows = await db.rawQuery('PRAGMA journal_mode = WAL');
          _journalMode = rows.isEmpty
              ? null
              : rows.first.values.first?.toString();
          await db.execute('PRAGMA synchronous = NORMAL');
          await db.execute('PRAGMA cache_size = -64000');
          await db.execute('PRAGMA temp_store = MEMORY');
          await db.execute('PRAGMA mmap_size = 268435456');
        } catch (_) {}
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      // A database written by a newer app version (older APK installed over
      // a newer one) is never changed: a copy is kept and the open fails, so
      // the app shows the "update the app" screen. sqflite closes the
      // database when this throws.
      onDowngrade: (db, oldVersion, newVersion) async {
        String? copy;
        try {
          copy = await copyDatabaseFiles(path, 'mykhata_downgrade');
        } catch (_) {}
        throw DatabaseDowngradeException(
          foundVersion: oldVersion,
          supportedVersion: newVersion,
          copyPath: copy,
        );
      },
      onOpen: (db) async {
        // Off only while the v8 rebuild ran (see onConfigure).
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
  }

  /// Refills the transaction search index from `transactions`, creating the
  /// FTS table and triggers when missing. Safe to call at any time. Returns
  /// false when this SQLite build has no FTS5 (search then uses LIKE only).
  Future<bool> rebuildSearchIndex() async {
    final db = await database;
    return db.transaction(DatabaseMigrations.createAndRebuildFts);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    AppLogger.info(
      'Database migration started',
      category: LogCategory.database,
      details: 'v$oldVersion → v$newVersion',
    );
    try {
      await DatabaseMigrations.migrate(db, oldVersion, newVersion);
      AppLogger.info(
        'Database migration completed',
        category: LogCategory.database,
        details: 'v$oldVersion → v$newVersion',
      );
    } catch (e, st) {
      AppLogger.error(
        'Database migration failed',
        category: LogCategory.database,
        details: 'v$oldVersion → v$newVersion',
        error: e,
        stackTrace: st,
      );
      rethrow;
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    AppLogger.info(
      'Database created',
      category: LogCategory.database,
      details: 'schema version $version',
    );
    // ── 1. Core schema (one batch) ────────────────────────────────────────
    final schemaBatch = db.batch();
    schemaBatch.execute(DatabaseTables.createAccountsTable);
    schemaBatch.execute(DatabaseTables.createCategoriesTable);
    schemaBatch.execute(DatabaseTables.createCategoryRulesTable);
    schemaBatch.execute(DatabaseTables.createTagsTable);
    schemaBatch.execute(DatabaseTables.createTransactionsTable);
    schemaBatch.execute(DatabaseTables.createTransactionTagsTable);
    schemaBatch.execute(DatabaseTables.createTransactionSplitsTable);
    schemaBatch.execute(DatabaseTables.createReceiptsTable);
    schemaBatch.execute(DatabaseTables.createBudgetsTable);
    schemaBatch.execute(DatabaseTables.createRecurringPaymentsTable);
    schemaBatch.execute(DatabaseTables.createSmsReviewQueueTable);
    schemaBatch.execute(DatabaseTables.createBalanceAdjustmentsTable);
    schemaBatch.execute(DatabaseTables.createAppLogsTable);
    schemaBatch.execute(DatabaseTables.createKhataPeopleTable);
    schemaBatch.execute(DatabaseTables.createKhataEntriesTable);
    schemaBatch.execute(DatabaseTables.createExpenseGroupsTable);
    schemaBatch.execute(DatabaseTables.createGroupMembersTable);
    schemaBatch.execute(DatabaseTables.createExpenseSplitsTable);
    schemaBatch.execute(DatabaseTables.createSplitParticipantsTable);
    for (final ddl in DatabaseTables.createTiffinTables) {
      schemaBatch.execute(ddl);
    }
    await schemaBatch.commit(noResult: true);

    // ── 2. FTS (failure is non-fatal) ─────────────────────────────────────
    // Without FTS5 on this SQLite build, search uses LIKE only.
    await DatabaseMigrations.createAndRebuildFts(db);

    // ── 3. Indexes ─────────────────────────────────────────────────────────
    final indexBatch = db.batch();
    for (final sql in DatabaseTables.createIndexes) {
      indexBatch.execute(sql);
    }
    for (final sql in DatabaseTables.createTiffinIndexes) {
      indexBatch.execute(sql);
    }
    await indexBatch.commit(noResult: true);

    // ── 4. Seed data ───────────────────────────────────────────────────────
    final seedBatch = db.batch();
    final now = DateTime.now().millisecondsSinceEpoch;

    for (final cat in DefaultCategories.list) {
      seedBatch.insert('categories', {
        'id': cat.id,
        'name': cat.name,
        'icon': cat.icon,
        'color': cat.color,
        'type': cat.type,
        'is_default': 1,
        'created_at': now,
      });
    }

    for (final tag in _defaultTags) {
      seedBatch.insert('tags', {'id': tag['id'], 'name': tag['name']});
    }

    for (final rule in _defaultRules) {
      seedBatch.insert('category_rules', {
        'id': rule['id'],
        'keyword': rule['keyword'],
        'category_id': rule['category_id'],
        'created_at': now,
      });
    }

    await seedBatch.commit(noResult: true);
  }

  /// Permanently deletes everything the user created, in ONE transaction:
  /// either all of it is removed or, if anything fails, none of it is.
  ///
  /// Kept: the schema, default categories, and the default tags and
  /// categorisation rules (any of those the user had deleted are put back), so
  /// the database ends up in the same state as a fresh install.
  ///
  /// No logging inside the transaction: [AppLogger] writes to this same
  /// database and would wait for the transaction to finish.
  Future<void> deleteAllUserData() async {
    final db = await database;

    await db.transaction((txn) async {
      // Children before parents: foreign keys are enforced.
      const userTables = [
        'tiffin_bulk_changes',
        'tiffin_bulk_operations',
        'tiffin_credit_ledger',
        'tiffin_meal_entries',
        'tiffin_meal_slots',
        'tiffin_schedule_versions',
        'tiffin_periods',
        'tiffin_providers',
        'split_participants',
        'expense_splits',
        'group_members',
        'expense_groups',
        'khata_entries',
        'khata_people',
        'transaction_splits',
        'transaction_tags',
        'receipts',
        'transactions',
        'balance_adjustments',
        'recurring_payments',
        'budgets',
        'sms_review_queue',
        'app_logs',
        'accounts',
      ];
      for (final table in userTables) {
        await txn.delete(table);
      }

      // User-created categories only. Their rules go with them (ON DELETE CASCADE).
      await txn.delete('categories', where: 'is_default = 0');

      // Tags and rules the app does not seed.
      final tagIds = [for (final t in _defaultTags) t['id']!];
      await txn.delete(
        'tags',
        where: 'id NOT IN (${List.filled(tagIds.length, '?').join(',')})',
        whereArgs: tagIds,
      );
      final ruleIds = [for (final r in _defaultRules) r['id']!];
      await txn.delete(
        'category_rules',
        where: 'id NOT IN (${List.filled(ruleIds.length, '?').join(',')})',
        whereArgs: ruleIds,
      );

      // Put back any default category, tag, or rule the user had removed.
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final cat in DefaultCategories.list) {
        await txn.insert('categories', {
          'id': cat.id,
          'name': cat.name,
          'icon': cat.icon,
          'color': cat.color,
          'type': cat.type,
          'is_default': 1,
          'created_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final tag in _defaultTags) {
        await txn.insert('tags', {
          'id': tag['id'],
          'name': tag['name'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final rule in _defaultRules) {
        await txn.insert('category_rules', {
          'id': rule['id'],
          'keyword': rule['keyword'],
          'category_id': rule['category_id'],
          'created_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });

    // Deleted rows otherwise linger in free pages and the WAL file. Not part of
    // the transaction (VACUUM cannot run inside one); failure is harmless.
    try {
      await db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {}
    try {
      await db.execute('VACUUM');
    } catch (_) {}
  }

  Future<void> close() async {
    _downgrade = null;
    final db = _database;
    if (db != null) {
      // Write what is queued while the connection still exists, then keep
      // later log writes from reopening the file while it is closed (a
      // restore replaces it). Writing resumes when the database is reopened.
      await AppLogger.flush();
      AppLogger.holdWrites();
      await db.close();
      _database = null;
    }
  }
}

/// The database file was written by a newer version of the app. It was not
/// opened for writing or changed; [copyPath] is a copy kept next to it.
class DatabaseDowngradeException implements Exception {
  final int foundVersion;
  final int supportedVersion;
  final String? copyPath;

  const DatabaseDowngradeException({
    required this.foundVersion,
    required this.supportedVersion,
    this.copyPath,
  });

  @override
  String toString() =>
      'DatabaseDowngradeException: database version $foundVersion is newer '
      'than the supported version $supportedVersion';
}

/// Another connection kept the database locked through every retry. No file
/// was deleted or changed.
class DatabaseLockedException implements Exception {
  final Object cause;

  const DatabaseLockedException(this.cause);

  @override
  String toString() => 'DatabaseLockedException: $cause';
}
