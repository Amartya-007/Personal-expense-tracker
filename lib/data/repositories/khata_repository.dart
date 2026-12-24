import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/money.dart';
import '../models/balance_adjustment_model.dart';
import '../models/khata_entry_model.dart';
import '../models/khata_person_model.dart';

class KhataPersonUsage {
  final int entries;
  final int splits;
  final int groups;

  const KhataPersonUsage({
    required this.entries,
    required this.splits,
    required this.groups,
  });

  bool get hasHistory => entries > 0 || splits > 0;

  String get summary {
    final parts = <String>[
      if (entries > 0) '$entries ledger entr${entries == 1 ? 'y' : 'ies'}',
      if (splits > 0) '$splits split expense${splits == 1 ? '' : 's'}',
      if (groups > 0) '$groups active group${groups == 1 ? '' : 's'}',
    ];
    return parts.join(', ');
  }
}

class KhataSummary {
  final double totalReceivable; // "You'll Get"
  final double totalPayable; // "You'll Give"
  final double netBalance; // totalReceivable - totalPayable
  final int activePeopleCount;

  const KhataSummary({
    required this.totalReceivable,
    required this.totalPayable,
    required this.netBalance,
    required this.activePeopleCount,
  });

  static const empty = KhataSummary(
    totalReceivable: 0.0,
    totalPayable: 0.0,
    netBalance: 0.0,
    activePeopleCount: 0,
  );
}

class KhataLedgerItem {
  final KhataEntryModel entry;
  final double runningBalance;

  const KhataLedgerItem({required this.entry, required this.runningBalance});
}

class KhataRepository {
  final DatabaseHelper _dbHelper;
  final _uuid = const Uuid();

  KhataRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  /// Creates a new person in the Khata system.
  Future<KhataPersonModel> createPerson({
    required String name,
    String? phone,
    String? notes,
    String? contactId,
    String? lookupKey,
    String source = 'manual',
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError('Person name cannot be empty');
    }

    final db = await _dbHelper.database;
    final now = DateTime.now();
    final person = KhataPersonModel(
      id: _uuid.v4(),
      name: trimmedName,
      phone: phone?.trim().isEmpty == true ? null : phone?.trim(),
      notes: notes?.trim().isEmpty == true ? null : notes?.trim(),
      contactId: contactId,
      lookupKey: lookupKey,
      source: source,
      isArchived: false,
      netBalance: 0.0,
      createdAt: now,
      updatedAt: now,
    );

    await db.insert('khata_people', person.toMap());
    await AppLogger.info(
      'Created Khata person',
      category: LogCategory.database,
      details: 'name: ${person.name}, id: ${person.id}',
    );
    return person;
  }

  /// Finds an existing person by contact ID, or returns null.
  Future<KhataPersonModel?> findPersonByContactId(String contactId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'khata_people',
      where: 'contact_id = ? AND is_archived = 0',
      whereArgs: [contactId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return KhataPersonModel.fromMap(rows.first);
  }

  /// Finds an existing person by phone number, or returns null.
  Future<KhataPersonModel?> findPersonByPhone(String phone) async {
    final trimmed = phone.trim();
    if (trimmed.isEmpty) return null;
    final db = await _dbHelper.database;
    final rows = await db.query(
      'khata_people',
      where: 'phone = ? AND is_archived = 0',
      whereArgs: [trimmed],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return KhataPersonModel.fromMap(rows.first);
  }

  /// Creates a new person from a selected device contact, or reuses existing.
  Future<KhataPersonModel> getOrCreatePersonFromContact({
    required String displayName,
    String? phone,
    String? contactId,
    String? lookupKey,
  }) async {
    if (contactId != null && contactId.isNotEmpty) {
      final existing = await findPersonByContactId(contactId);
      if (existing != null) return existing;
    }
    if (phone != null && phone.trim().isNotEmpty) {
      final existing = await findPersonByPhone(phone.trim());
      if (existing != null) {
        // Link contact ID if missing
        if (contactId != null && existing.contactId == null) {
          final db = await _dbHelper.database;
          await db.update(
            'khata_people',
            {'contact_id': contactId, 'lookup_key': lookupKey},
            where: 'id = ?',
            whereArgs: [existing.id],
          );
          return existing.copyWith(contactId: contactId, lookupKey: lookupKey);
        }
        return existing;
      }
    }

    return createPerson(
      name: displayName,
      phone: phone,
      contactId: contactId,
      lookupKey: lookupKey,
      source: 'contact',
    );
  }

  /// Returns the names of groups that [personId] belongs to.
  Future<List<String>> getPersonGroupNames(String personId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
      '''
      SELECT g.name 
      FROM group_members m
      JOIN expense_groups g ON m.group_id = g.id
      WHERE m.person_id = ? AND g.is_archived = 0
      ORDER BY g.name ASC
    ''',
      [personId],
    );
    return rows.map((r) => r['name'] as String).toList();
  }

  /// Returns historical expense splits that [personId] participated in.
  Future<List<Map<String, dynamic>>> getPersonSplitsHistory(
    String personId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
      '''
      SELECT 
        s.id AS split_id,
        s.title,
        s.total_amount,
        s.date,
        p.allocated_amount,
        p.is_settled,
        p.is_payer
      FROM split_participants p
      JOIN expense_splits s ON p.split_id = s.id
      WHERE p.person_id = ?
      ORDER BY s.date DESC
    ''',
      [personId],
    );
    // Amounts come back in rupees, like every model field.
    return [
      for (final r in rows)
        {
          ...r,
          'total_amount': Money.rupeesFromDb(r['total_amount']),
          'allocated_amount': Money.rupeesFromDb(r['allocated_amount']),
        },
    ];
  }

  /// Updates person details (name, phone, notes).
  Future<void> updatePerson(KhataPersonModel person) async {
    final trimmedName = person.name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError('Person name cannot be empty');
    }

    final db = await _dbHelper.database;
    final now = DateTime.now();

    await db.update(
      'khata_people',
      {
        'name': trimmedName,
        'phone': person.phone?.trim().isEmpty == true
            ? null
            : person.phone?.trim(),
        'notes': person.notes?.trim().isEmpty == true
            ? null
            : person.notes?.trim(),
        'updated_at': now.millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [person.id],
    );
  }

  /// Counts ledger entries, split participations, and active group memberships
  /// referencing [personId] so removal can safely preserve financial history.
  Future<KhataPersonUsage> getPersonUsage(String personId) async {
    final db = await _dbHelper.database;
    final entries =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM khata_entries WHERE person_id = ?',
            [personId],
          ),
        ) ??
        0;
    final splits =
        Sqflite.firstIntValue(
          await db.rawQuery(
            '''
            SELECT COUNT(DISTINCT s.id)
            FROM expense_splits s
            LEFT JOIN split_participants sp ON s.id = sp.split_id
            WHERE s.payer_person_id = ? OR sp.person_id = ?
            ''',
            [personId, personId],
          ),
        ) ??
        0;
    final groups =
        Sqflite.firstIntValue(
          await db.rawQuery(
            '''
            SELECT COUNT(*)
            FROM group_members m
            JOIN expense_groups g ON m.group_id = g.id
            WHERE m.person_id = ? AND g.is_archived = 0
            ''',
            [personId],
          ),
        ) ??
        0;
    return KhataPersonUsage(entries: entries, splits: splits, groups: groups);
  }

  /// Archives or unarchives a person.
  Future<void> setArchived(String personId, bool isArchived) async {
    final db = await _dbHelper.database;
    await db.update(
      'khata_people',
      {
        'is_archived': isArchived ? 1 : 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [personId],
    );
    await AppLogger.info(
      isArchived ? 'Archived Khata person' : 'Unarchived Khata person',
      category: LogCategory.database,
      details: 'id: $personId',
    );
  }

  /// Permanently deletes a person and cascades to all ledger entries.
  ///
  /// Every entry that moved an account balance is reversed first, in the same
  /// transaction, so the account balances stay correct.
  Future<void> deletePerson(String personId) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'khata_entries',
        columns: ['id'],
        where: 'person_id = ? AND account_id IS NOT NULL',
        whereArgs: [personId],
      );
      for (final r in rows) {
        await deleteEntryTxn(txn, r['id'] as String);
      }
      await txn.delete('khata_people', where: 'id = ?', whereArgs: [personId]);
    });
    await AppLogger.info(
      'Deleted Khata person',
      category: LogCategory.database,
      details: 'id: $personId',
    );
  }

  /// Fetches people with their computed net balance and latest entry date.
  Future<List<KhataPersonModel>> getPeople({
    bool includeArchived = false,
    String? searchQuery,
    String? filter, // 'all', 'receivable', 'payable', 'settled'
  }) async {
    final db = await _dbHelper.database;

    final conditions = <String>[];
    final args = <dynamic>[];

    if (!includeArchived) {
      conditions.add('p.is_archived = 0');
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      conditions.add('(p.name LIKE ? OR p.phone LIKE ?)');
      final term = '%${searchQuery.trim()}%';
      args.addAll([term, term]);
    }

    final whereClause = conditions.isNotEmpty
        ? 'WHERE ${conditions.join(' AND ')}'
        : '';

    final query =
        '''
      SELECT 
        p.*,
        COALESCE(SUM(e.amount * e.sign), 0.0) as net_balance,
        MAX(e.date) as last_entry_date
      FROM khata_people p
      LEFT JOIN khata_entries e ON p.id = e.person_id
      $whereClause
      GROUP BY p.id
      ORDER BY p.name COLLATE NOCASE ASC
    ''';

    final rows = await db.rawQuery(query, args);
    var list = rows.map((r) => KhataPersonModel.fromMap(r)).toList();

    if (filter != null && filter != 'all') {
      if (filter == 'receivable') {
        list = list.where((p) => p.isReceivable).toList();
      } else if (filter == 'payable') {
        list = list.where((p) => p.isPayable).toList();
      } else if (filter == 'settled') {
        list = list.where((p) => p.isSettled).toList();
      }
    }

    return list;
  }

  /// Fetches a single person by ID with net balance.
  Future<KhataPersonModel?> getPersonById(String personId) async {
    final db = await _dbHelper.database;
    final query = '''
      SELECT 
        p.*,
        COALESCE(SUM(e.amount * e.sign), 0.0) as net_balance,
        MAX(e.date) as last_entry_date
      FROM khata_people p
      LEFT JOIN khata_entries e ON p.id = e.person_id
      WHERE p.id = ?
      GROUP BY p.id
    ''';
    final rows = await db.rawQuery(query, [personId]);
    if (rows.isEmpty) return null;
    return KhataPersonModel.fromMap(rows.first);
  }

  /// Fetches chronological ledger entries for a person with running balances.
  Future<List<KhataLedgerItem>> getLedgerEntries(
    String personId, {
    KhataEntryType? typeFilter,
  }) async {
    final db = await _dbHelper.database;
    final query = '''
      SELECT e.*, a.name as account_name
      FROM khata_entries e
      LEFT JOIN accounts a ON e.account_id = a.id
      WHERE e.person_id = ?
      ORDER BY e.date ASC, e.created_at ASC, e.id ASC
    ''';

    final rows = await db.rawQuery(query, [personId]);
    final entries = rows.map((r) => KhataEntryModel.fromMap(r)).toList();

    var runningPaise = 0;
    final allItems = <KhataLedgerItem>[];

    for (final e in entries) {
      runningPaise += Money.toPaise(e.amount) * e.sign;
      allItems.add(
        KhataLedgerItem(
          entry: e,
          runningBalance: Money.fromPaise(runningPaise),
        ),
      );
    }

    if (typeFilter != null) {
      return allItems.where((item) => item.entry.type == typeFilter).toList();
    }

    // Return in reverse chronological order for display, but each item carries
    // its exact historical running balance.
    return allItems.reversed.toList();
  }

  /// Effect of an entry on the user's own cash account, in paise.
  ///
  /// lent / repaymentMade: cash goes out. borrowed / repaymentReceived: cash
  /// comes in. settlement: sign -1 collects a receivable (cash in), sign +1
  /// pays a payable (cash out).
  static int _cashDeltaPaise(KhataEntryType type, int sign, int amountPaise) {
    switch (type) {
      case KhataEntryType.lent:
      case KhataEntryType.repaymentMade:
        return -amountPaise;
      case KhataEntryType.borrowed:
      case KhataEntryType.repaymentReceived:
        return amountPaise;
      case KhataEntryType.settlement:
        return sign == -1 ? amountPaise : -amountPaise;
    }
  }

  /// Moves an account balance by [deltaPaise] and records the adjustment.
  /// With [mustExist] false a missing account is skipped (the account was
  /// deleted after the entry was written).
  Future<void> _moveAccountTxn(
    DatabaseExecutor txn,
    String accountId,
    int deltaPaise,
    String reason,
    DateTime now, {
    required bool mustExist,
  }) async {
    final rows = await txn.query(
      'accounts',
      columns: ['current_balance'],
      where: 'id = ?',
      whereArgs: [accountId],
    );
    if (rows.isEmpty) {
      if (mustExist) throw StateError('Linked account not found');
      return;
    }
    final prevPaise = (rows.first['current_balance'] as num).round();
    final newPaise = prevPaise + deltaPaise;

    await txn.insert(
      'balance_adjustments',
      BalanceAdjustmentModel(
        id: _uuid.v4(),
        accountId: accountId,
        previousBalance: Money.fromPaise(prevPaise),
        newBalance: Money.fromPaise(newPaise),
        adjustmentAmount: Money.fromPaise(deltaPaise),
        reason: reason,
        createdAt: now,
      ).toMap(),
    );
    await txn.update(
      'accounts',
      {'current_balance': newPaise, 'updated_at': now.millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [accountId],
    );
  }

  /// Writes [entry] inside [txn]: moves the linked account balance (with a
  /// balance adjustment record), inserts the entry and touches the person.
  /// The single writer of `khata_entries` for manual entries, settlements and
  /// expense-split entries.
  Future<void> addEntryTxn(DatabaseExecutor txn, KhataEntryModel entry) async {
    final accountId = entry.accountId;
    if (accountId != null && accountId.isNotEmpty) {
      final person = await txn.query(
        'khata_people',
        columns: ['name'],
        where: 'id = ?',
        whereArgs: [entry.personId],
      );
      final name = person.isNotEmpty ? person.first['name'] as String : 'Khata';
      await _moveAccountTxn(
        txn,
        accountId,
        _cashDeltaPaise(entry.type, entry.sign, Money.toPaise(entry.amount)),
        'Khata: ${entry.type.label} ($name)',
        entry.updatedAt,
        mustExist: true,
      );
    }
    await txn.insert('khata_entries', entry.toMap());
    await txn.update(
      'khata_people',
      {'updated_at': entry.updatedAt.millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [entry.personId],
    );
  }

  /// Deletes an entry inside [txn] and reverses its account balance effect.
  Future<void> deleteEntryTxn(DatabaseExecutor txn, String entryId) async {
    final rows = await txn.query(
      'khata_entries',
      where: 'id = ?',
      whereArgs: [entryId],
    );
    if (rows.isEmpty) return;
    final entry = KhataEntryModel.fromMap(rows.first);

    final accountId = entry.accountId;
    if (accountId != null) {
      await _moveAccountTxn(
        txn,
        accountId,
        -_cashDeltaPaise(entry.type, entry.sign, Money.toPaise(entry.amount)),
        'Reversal: Deleted Khata entry (${entry.type.label})',
        DateTime.now(),
        mustExist: false,
      );
    }
    await txn.delete('khata_entries', where: 'id = ?', whereArgs: [entryId]);
  }

  /// A person's net balance in paise (positive: they owe the user).
  Future<int> netBalancePaiseTxn(DatabaseExecutor txn, String personId) async {
    final rows = await txn.rawQuery(
      'SELECT COALESCE(SUM(amount * sign), 0) FROM khata_entries WHERE person_id = ?',
      [personId],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  /// Records a new Khata entry atomically.
  /// If [accountId] is provided, updates account balance and creates a balance adjustment record.
  Future<KhataEntryModel> addEntry({
    required String personId,
    required KhataEntryType type,
    required double amount,
    required DateTime date,
    int? signOverride,
    String? notes,
    DateTime? dueDate,
    String? accountId,
  }) async {
    if (amount <= 0) {
      throw ArgumentError('Amount must be greater than zero');
    }

    // Sign on the person's net balance:
    // +1: user is owed more / owes less. -1: user is owed less / owes more.
    final int sign;
    if (signOverride != null) {
      sign = signOverride;
    } else {
      switch (type) {
        case KhataEntryType.lent:
        case KhataEntryType.repaymentMade:
          sign = 1;
          break;
        case KhataEntryType.repaymentReceived:
        case KhataEntryType.borrowed:
          sign = -1;
          break;
        case KhataEntryType.settlement:
          throw ArgumentError('Use settlePerson() for settlement entries');
      }
    }

    final db = await _dbHelper.database;
    final now = DateTime.now();
    final entry = KhataEntryModel(
      id: _uuid.v4(),
      personId: personId,
      type: type,
      amount: amount,
      sign: sign,
      date: date,
      notes: notes?.trim().isEmpty == true ? null : notes?.trim(),
      dueDate: dueDate,
      accountId: accountId,
      isSettled: false,
      createdAt: now,
      updatedAt: now,
    );

    await db.transaction((txn) => addEntryTxn(txn, entry));

    await AppLogger.info(
      'Added Khata entry',
      category: LogCategory.transactions,
      details: 'type: ${type.toDbString()}, amount: $amount, person: $personId',
    );

    return entry;
  }

  /// Settles a person's balance (full or partial). The amount cannot exceed
  /// what is outstanding. The balance check and the write share one
  /// transaction.
  Future<KhataEntryModel> settlePerson(
    String personId, {
    required double amount,
    DateTime? date,
    String? accountId,
    String? notes,
  }) async {
    final db = await _dbHelper.database;
    final now = DateTime.now();
    final entry = await db.transaction((txn) async {
      final exists = await txn.query(
        'khata_people',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [personId],
      );
      if (exists.isEmpty) throw StateError('Person not found');

      final net = await netBalancePaiseTxn(txn, personId);
      if (net == 0) throw StateError('Person balance is already settled');
      if (amount <= 0) {
        throw ArgumentError('Settlement amount must be positive');
      }
      if (Money.toPaise(amount) > net.abs()) {
        throw ArgumentError('Settlement is more than the outstanding balance');
      }

      // Settlement moves the balance towards zero: a receivable (net > 0)
      // needs sign -1, a payable sign +1.
      final settlement = KhataEntryModel(
        id: _uuid.v4(),
        personId: personId,
        type: KhataEntryType.settlement,
        amount: amount,
        sign: net > 0 ? -1 : 1,
        date: date ?? now,
        notes: notes ?? 'Settlement',
        accountId: accountId,
        createdAt: now,
        updatedAt: now,
      );
      await addEntryTxn(txn, settlement);
      return settlement;
    });

    await AppLogger.info(
      'Settled Khata balance',
      category: LogCategory.transactions,
      details: 'amount: $amount, person: $personId',
    );
    return entry;
  }

  /// Deletes a Khata entry and reverses any associated account balance adjustment atomically.
  Future<void> deleteEntry(String entryId) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) => deleteEntryTxn(txn, entryId));

    await AppLogger.info(
      'Deleted Khata entry',
      category: LogCategory.transactions,
      details: 'id: $entryId',
    );
  }

  /// Entries written for expense splits before they were linked to their
  /// split (`split_id` is null, notes start with "Split: "). They are only
  /// listed, never changed or deleted.
  Future<List<KhataEntryModel>> findUnlinkedSplitEntries() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'khata_entries',
      where: "split_id IS NULL AND notes LIKE 'Split: %'",
      orderBy: 'date DESC',
    );
    return rows.map(KhataEntryModel.fromMap).toList();
  }

  /// Calculates total receivables, payables, and net balance in one query.
  Future<KhataSummary> getSummary() async {
    final db = await _dbHelper.database;
    // A balance of at least one paisa counts, the same threshold as
    // KhataPersonModel.isReceivable / isPayable.
    final rows = await db.rawQuery('''
      SELECT
        COALESCE(SUM(CASE WHEN nb > 0 THEN nb END), 0) AS receivable,
        COALESCE(SUM(CASE WHEN nb < 0 THEN -nb END), 0) AS payable,
        COUNT(*) AS people
      FROM (
        SELECT COALESCE(SUM(e.amount * e.sign), 0) AS nb
        FROM khata_people p
        LEFT JOIN khata_entries e ON e.person_id = p.id
        WHERE p.is_archived = 0
        GROUP BY p.id
      )
    ''');
    final r = rows.first;
    final people = (r['people'] as num).toInt();
    if (people == 0) return KhataSummary.empty;

    final receivable = (r['receivable'] as num).round();
    final payable = (r['payable'] as num).round();
    return KhataSummary(
      totalReceivable: Money.fromPaise(receivable),
      totalPayable: Money.fromPaise(payable),
      netBalance: Money.fromPaise(receivable - payable),
      activePeopleCount: people,
    );
  }
}
