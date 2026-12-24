import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/money.dart';
import '../models/expense_split_model.dart';
import '../models/khata_entry_model.dart';
import '../models/split_participant_model.dart';
import 'khata_repository.dart';

class ExpenseSplitRepository {
  final DatabaseHelper _dbHelper;
  final KhataRepository _khata;
  final _uuid = const Uuid();

  ExpenseSplitRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _khata = KhataRepository(dbHelper: dbHelper);

  /// Creates a new expense split record and its associated participant allocations.
  ///
  /// Preserves historical participant snapshots (name and phone).
  /// If [recordInKhataLedger] is true, records the corresponding peer debt in
  /// `khata_entries` (linked by `split_id`) so that the person's ledger balance
  /// accurately reflects what they owe. The entries go through the same writer
  /// as manual Khata entries, so with an [accountId] the account balance moves
  /// and a balance adjustment is recorded. Everything happens in one transaction.
  Future<ExpenseSplitModel> createSplit({
    required ExpenseSplitModel split,
    required List<SplitParticipantModel> participants,
    bool recordInKhataLedger = false,
    String? accountId,
  }) async {
    final db = await _dbHelper.database;
    final now = DateTime.now();
    final splitId = split.id.isEmpty ? _uuid.v4() : split.id;

    final updatedSplit = split.copyWith(
      id: splitId,
      createdAt: now,
      updatedAt: now,
    );

    await db.transaction((txn) async {
      await txn.insert('expense_splits', updatedSplit.toMap());
      final stored = await _insertParticipants(txn, splitId, participants, now);
      if (recordInKhataLedger) {
        await _writeLedgerTxn(txn, updatedSplit, stored, accountId, now);
      }
    });

    await AppLogger.info(
      'Created expense split',
      category: LogCategory.database,
      details: 'id: $splitId, title: ${split.title}, total: ${split.totalAmount}',
    );

    return getSplitById(splitId).then((s) => s ?? updatedSplit);
  }

  Future<List<SplitParticipantModel>> _insertParticipants(
    DatabaseExecutor txn,
    String splitId,
    List<SplitParticipantModel> participants,
    DateTime now,
  ) async {
    final stored = <SplitParticipantModel>[];
    for (final p in participants) {
      final participant = p.copyWith(
        id: p.id.isEmpty ? _uuid.v4() : p.id,
        splitId: splitId,
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('split_participants', participant.toMap());
      stored.add(participant);
    }
    return stored;
  }

  /// Writes the Khata entries for a split (and for participants already
  /// marked settled) through [KhataRepository.addEntryTxn].
  Future<void> _writeLedgerTxn(
    DatabaseExecutor txn,
    ExpenseSplitModel split,
    List<SplitParticipantModel> participants,
    String? accountId,
    DateTime now,
  ) async {
    for (final p in participants) {
      if (p.personId == null || p.allocatedAmount <= 0) continue;

      final String? personId;
      final KhataEntryType type;
      if (split.isUserPayer && !p.isUser && !p.isPayer) {
        // User paid for this person: the person owes the user.
        personId = p.personId;
        type = KhataEntryType.lent;
      } else if (!split.isUserPayer && p.isUser && split.payerPersonId != null) {
        // Person paid for the user: the user owes that person.
        personId = split.payerPersonId;
        type = KhataEntryType.borrowed;
      } else {
        continue;
      }

      await _khata.addEntryTxn(
        txn,
        KhataEntryModel(
          id: _uuid.v4(),
          personId: personId!,
          type: type,
          amount: p.allocatedAmount,
          sign: type == KhataEntryType.lent ? 1 : -1,
          date: split.date,
          notes: 'Split: ${split.title}',
          accountId: accountId,
          splitId: split.id,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    for (final p in participants) {
      if (p.isSettled) await _settleLedgerTxn(txn, split, p, now);
    }
  }

  /// The person whose ledger carries [p]'s share of [split].
  static String? _ledgerPersonId(
    ExpenseSplitModel split,
    SplitParticipantModel p,
  ) {
    if (p.isPayer) return null;
    return p.isUser ? split.payerPersonId : p.personId;
  }

  /// Adds a settlement entry for [p] when the split was recorded in the
  /// ledger. The amount is capped at what the person still owes in that
  /// direction, and nothing is added when a settlement already exists.
  Future<void> _settleLedgerTxn(
    DatabaseExecutor txn,
    ExpenseSplitModel split,
    SplitParticipantModel p,
    DateTime now,
  ) async {
    final personId = _ledgerPersonId(split, p);
    if (personId == null) return;

    final rows = await txn.query(
      'khata_entries',
      where: 'split_id = ? AND person_id = ? '
          "AND type IN ('lent', 'borrowed', 'settlement')",
      whereArgs: [split.id, personId],
    );
    final entries = rows.map(KhataEntryModel.fromMap).toList();
    final debt = entries
        .where((e) => e.type != KhataEntryType.settlement)
        .firstOrNull;
    if (debt == null || entries.any((e) => e.type == KhataEntryType.settlement)) {
      return;
    }

    final net = await _khata.netBalancePaiseTxn(txn, personId);
    final outstanding = debt.sign > 0 ? net : -net;
    final cappedPaise = math.min(Money.toPaise(debt.amount), outstanding);
    if (cappedPaise <= 0) return;

    await _khata.addEntryTxn(
      txn,
      KhataEntryModel(
        id: _uuid.v4(),
        personId: personId,
        type: KhataEntryType.settlement,
        amount: Money.fromPaise(cappedPaise),
        sign: -debt.sign,
        date: now,
        notes: 'Settled: ${split.title}',
        accountId: debt.accountId,
        splitId: split.id,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  /// Fetches splits filtered by optional [groupId] or [personId].
  Future<List<ExpenseSplitModel>> getSplits({
    String? groupId,
    String? personId,
    int limit = 50,
    int offset = 0,
  }) async {
    final db = await _dbHelper.database;
    String? where;
    List<dynamic> whereArgs = [];

    if (groupId != null) {
      where = 's.group_id = ?';
      whereArgs.add(groupId);
    } else if (personId != null) {
      where =
          's.id IN (SELECT split_id FROM split_participants WHERE person_id = ?)';
      whereArgs.add(personId);
    }

    final sql = '''
      SELECT 
        s.*,
        g.name AS group_name,
        p.name AS payer_name
      FROM expense_splits s
      LEFT JOIN expense_groups g ON s.group_id = g.id
      LEFT JOIN khata_people p ON s.payer_person_id = p.id
      ${where != null ? 'WHERE $where' : ''}
      ORDER BY s.date DESC, s.created_at DESC
      LIMIT ? OFFSET ?
    ''';
    whereArgs.addAll([limit, offset]);

    final rows = await db.rawQuery(sql, whereArgs);
    if (rows.isEmpty) return const [];

    // One query for every participant of the page, grouped here.
    final ids = [for (final r in rows) r['id'] as String];
    final participantRows = await db.query(
      'split_participants',
      where: 'split_id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids,
      orderBy: 'is_payer DESC, allocated_amount DESC',
    );
    final bySplit = <String, List<SplitParticipantModel>>{};
    for (final pr in participantRows) {
      bySplit
          .putIfAbsent(pr['split_id'] as String, () => [])
          .add(SplitParticipantModel.fromMap(pr));
    }

    return [
      for (final row in rows)
        ExpenseSplitModel.fromMap(
          row,
          participants: bySplit[row['id'] as String] ?? const [],
        ),
    ];
  }

  /// Gets a single split by [id] with all its participants.
  Future<ExpenseSplitModel?> getSplitById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT 
        s.*,
        g.name AS group_name,
        p.name AS payer_name
      FROM expense_splits s
      LEFT JOIN expense_groups g ON s.group_id = g.id
      LEFT JOIN khata_people p ON s.payer_person_id = p.id
      WHERE s.id = ?
      LIMIT 1
    ''', [id]);

    if (rows.isEmpty) return null;

    final participantRows = await db.query(
      'split_participants',
      where: 'split_id = ?',
      whereArgs: [id],
      orderBy: 'is_payer DESC, allocated_amount DESC',
    );
    final participants =
        participantRows.map((pr) => SplitParticipantModel.fromMap(pr)).toList();

    return ExpenseSplitModel.fromMap(rows.first, participants: participants);
  }

  /// Updates an existing split and replaces its participant allocations.
  ///
  /// When the split was recorded in the Khata ledger, its entries are reversed
  /// and written again from the new allocations in the same transaction, on the
  /// account the original entries used.
  Future<void> updateSplit({
    required ExpenseSplitModel split,
    required List<SplitParticipantModel> participants,
  }) async {
    final db = await _dbHelper.database;
    final now = DateTime.now();

    await db.transaction((txn) async {
      final linked = await txn.query(
        'khata_entries',
        columns: ['id', 'account_id'],
        where: 'split_id = ?',
        whereArgs: [split.id],
        orderBy: 'created_at ASC, id ASC',
      );

      await txn.update(
        'expense_splits',
        {
          'title': split.title.trim(),
          'total_amount': Money.toPaise(split.totalAmount),
          'payer_type': split.payerType,
          'payer_person_id': split.payerPersonId,
          'group_id': split.groupId,
          'split_mode': split.splitMode.toDbString(),
          'date': split.date.millisecondsSinceEpoch,
          'notes': split.notes?.trim().isEmpty == true ? null : split.notes?.trim(),
          'updated_at': now.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [split.id],
      );

      // Re-insert participants
      await txn.delete(
        'split_participants',
        where: 'split_id = ?',
        whereArgs: [split.id],
      );
      final stored = await _insertParticipants(txn, split.id, participants, now);

      if (linked.isNotEmpty) {
        for (final row in linked) {
          await _khata.deleteEntryTxn(txn, row['id'] as String);
        }
        await _writeLedgerTxn(
          txn,
          split.copyWith(title: split.title.trim()),
          stored,
          linked.first['account_id'] as String?,
          now,
        );
      }
    });

    await AppLogger.info(
      'Updated expense split',
      category: LogCategory.database,
      details: 'id: ${split.id}',
    );
  }

  /// Deletes an expense split and its participants. Its Khata entries are
  /// deleted through the reversing path first, so account balances return to
  /// what they were before the split.
  Future<void> deleteSplit(String id) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final linked = await txn.query(
        'khata_entries',
        columns: ['id'],
        where: 'split_id = ?',
        whereArgs: [id],
        orderBy: 'created_at DESC, id DESC',
      );
      for (final row in linked) {
        await _khata.deleteEntryTxn(txn, row['id'] as String);
      }
      await txn.delete('expense_splits', where: 'id = ?', whereArgs: [id]);
    });
    await AppLogger.info(
      'Deleted expense split',
      category: LogCategory.database,
      details: 'id: $id',
    );
  }

  /// Marks a specific participant as settled or unsettled.
  ///
  /// For a split recorded in the Khata ledger, settling adds a settlement
  /// entry (capped at the outstanding balance) and unsettling removes it, in
  /// the same transaction.
  Future<void> setParticipantSettled(String participantId, bool settled) async {
    final db = await _dbHelper.database;
    final now = DateTime.now();

    await db.transaction((txn) async {
      await txn.update(
        'split_participants',
        {
          'is_settled': settled ? 1 : 0,
          'updated_at': now.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [participantId],
      );

      final pRows = await txn.query(
        'split_participants',
        where: 'id = ?',
        whereArgs: [participantId],
      );
      if (pRows.isEmpty) return;
      final participant = SplitParticipantModel.fromMap(pRows.first);
      final splitId = participant.splitId;

      final sRows = await txn.query(
        'expense_splits',
        where: 'id = ?',
        whereArgs: [splitId],
      );
      if (sRows.isNotEmpty) {
        final split = ExpenseSplitModel.fromMap(sRows.first);
        final personId = _ledgerPersonId(split, participant);
        if (personId != null) {
          if (settled) {
            await _settleLedgerTxn(txn, split, participant, now);
          } else {
            final settlements = await txn.query(
              'khata_entries',
              columns: ['id'],
              where: "split_id = ? AND person_id = ? AND type = 'settlement'",
              whereArgs: [splitId, personId],
            );
            for (final row in settlements) {
              await _khata.deleteEntryTxn(txn, row['id'] as String);
            }
          }
        }
      }

      // Check if all non-payer participants in this split are settled
      final unsettled = await txn.query(
        'split_participants',
        where: 'split_id = ? AND is_settled = 0 AND is_payer = 0',
        whereArgs: [splitId],
      );
      await txn.update(
        'expense_splits',
        {
          'is_settled': unsettled.isEmpty ? 1 : 0,
          'updated_at': now.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [splitId],
      );
    });
  }
}