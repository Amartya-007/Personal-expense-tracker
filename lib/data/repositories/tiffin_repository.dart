import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/database_helper.dart';
import '../../domain/tiffin/bulk_skip_planner.dart';
import '../../domain/tiffin/carry_policy.dart';
import '../../domain/tiffin/ledger.dart';
import '../../domain/tiffin/schedule_resolver.dart';
import '../../domain/tiffin/tiffin_dates.dart';
import '../../domain/tiffin/tiffin_types.dart';
import '../../domain/tiffin/validators.dart';
import '../models/tiffin_models.dart';

/// A rule or validation failure. The message is safe to show to the user.
class TiffinException implements Exception {
  const TiffinException(this.message);

  final String message;

  @override
  String toString() => message;
}

class UndoResult {
  const UndoResult({required this.restored, required this.leftUnchanged});

  final int restored;
  final int leftUnchanged;
}

/// The single provider with its periods and schedule history.
class TiffinConfig {
  const TiffinConfig({
    required this.provider,
    required this.periods,
    required this.versions,
    required this.slotRows,
  });

  final TiffinProviderRow provider;

  /// Sorted by start date.
  final List<Period> periods;

  /// Enabled slots only, as used by the domain functions.
  final List<ScheduleVersion> versions;

  /// Every stored slot, including disabled ones, for the schedule editor.
  final List<TiffinSlotRow> slotRows;

  CreditPolicy get policy =>
      policyFromColumns(provider.policyType, provider.policyValue);
}

/// One month of entries plus per-period ledger totals and status counts.
class MonthSnapshot {
  const MonthSnapshot({
    required this.config,
    required this.entries,
    required this.totals,
    required this.statusCounts,
  });

  final TiffinConfig? config;
  final List<MealEntry> entries;
  final Map<String, PeriodTotals> totals;

  /// Entries per period and status across all months.
  final Map<String, Map<MealStatus, int>> statusCounts;
}

const _policyNames = {
  CreditPolicyType.carryAll: 'carry_all',
  CreditPolicyType.carryCapped: 'carry_capped',
  CreditPolicyType.expireAfterDays: 'expire_after_days',
  CreditPolicyType.noCarry: 'no_carry',
};

String policyTypeName(CreditPolicyType t) => _policyNames[t]!;

CreditPolicy policyFromColumns(String type, int? value) => CreditPolicy(
  _policyNames.entries.firstWhere((e) => e.value == type).key,
  value,
);

const _ledgerNames = {
  LedgerType.grant: 'grant',
  LedgerType.consume: 'consume',
  LedgerType.restore: 'restore',
  LedgerType.carryIn: 'carry_in',
  LedgerType.carryOut: 'carry_out',
  LedgerType.expire: 'expire',
  LedgerType.adjust: 'adjust',
};

String ledgerTypeName(LedgerType t) => _ledgerNames[t]!;

/// History filters; every set field narrows the result (AND).
class HistoryFilter {
  const HistoryFilter({
    this.month,
    this.start,
    this.end,
    this.status,
    this.slotKey,
  });

  /// 'YYYY-MM'.
  final String? month;

  /// Inclusive ISO dates.
  final String? start;
  final String? end;
  final MealStatus? status;
  final String? slotKey;
}

typedef BulkOperationRow = TiffinBulkRow;

class TiffinRepository {
  TiffinRepository({DatabaseHelper? helper, DateTime Function()? now})
    : _dbHelper = helper ?? DatabaseHelper.instance,
      _now = now ?? DateTime.now;

  final DatabaseHelper _dbHelper;
  final DateTime Function() _now;
  final Uuid _uuid = const Uuid();

  String get _today => isoDate(_now());
  int get _nowMs => _now().millisecondsSinceEpoch;

  // ---------------------------------------------------------------- Configuration

  Future<TiffinConfig?> loadConfig() async {
    final db = await _dbHelper.database;
    return _loadConfig(db);
  }

  Future<TiffinConfig?> _loadConfig(DatabaseExecutor db) async {
    final providers = await db.query(
      'tiffin_providers',
      orderBy: 'created_at ASC, id ASC',
      limit: 1,
    );
    if (providers.isEmpty) return null;
    final provider = TiffinProviderRow.fromMap(providers.first);

    final periods = (await _periodRows(db)).map(_toPeriod).toList();

    final versionMaps = await db.query(
      'tiffin_schedule_versions',
      where: 'provider_id = ?',
      whereArgs: [provider.id],
      orderBy: 'effective_from ASC',
    );
    final slotMaps = await db.rawQuery(
      '''SELECT s.* FROM tiffin_meal_slots s
         JOIN tiffin_schedule_versions v ON v.id = s.version_id
         WHERE v.provider_id = ?
         ORDER BY s.weekday, s.scheduled_minutes, s.sort_order''',
      [provider.id],
    );
    final slotRows = slotMaps.map(TiffinSlotRow.fromMap).toList();
    final versions = <ScheduleVersion>[];
    for (final vm in versionMaps) {
      final v = TiffinVersionRow.fromMap(vm);
      final byDay = <int, List<SlotDef>>{};
      for (final s in slotRows.where(
        (s) => s.versionId == v.id && s.isEnabled,
      )) {
        (byDay[s.weekday] ??= []).add(
          SlotDef(
            name: s.name,
            key: s.slotKey,
            minutes: s.scheduledMinutes,
            sortOrder: s.sortOrder,
          ),
        );
      }
      versions.add(
        ScheduleVersion(
          id: v.id,
          effectiveFrom: v.effectiveFrom,
          slotsByWeekday: byDay,
        ),
      );
    }
    return TiffinConfig(
      provider: provider,
      periods: periods,
      versions: versions,
      slotRows: slotRows,
    );
  }

  Future<List<TiffinPeriodRow>> _periodRows(DatabaseExecutor db) async {
    final maps = await db.query(
      'tiffin_periods',
      orderBy: 'start_date ASC, id ASC',
    );
    return maps.map(TiffinPeriodRow.fromMap).toList();
  }

  Period _toPeriod(TiffinPeriodRow r) => Period(
    id: r.id,
    start: r.startDate,
    end: r.endDate,
    allocation: r.allocation,
    policy: policyFromColumns(r.policyType, r.policyValue),
  );

  /// Creates the provider, or updates its name and policy. A policy change
  /// applies to periods created afterwards; existing periods keep their snapshot.
  Future<void> saveProvider({
    required String name,
    required CreditPolicy policy,
  }) async {
    final error = validateProviderName(name) ?? validatePolicy(policy);
    if (error != null) throw TiffinException(error);
    final db = await _dbHelper.database;
    final now = _nowMs;
    await db.transaction((txn) async {
      final existing = await txn.query(
        'tiffin_providers',
        orderBy: 'created_at ASC, id ASC',
        limit: 1,
      );
      final values = {
        'name': name.trim(),
        'policy_type': policyTypeName(policy.type),
        'policy_value': policy.value,
        'updated_at': now,
      };
      if (existing.isEmpty) {
        await txn.insert('tiffin_providers', {
          'id': _uuid.v4(),
          'created_at': now,
          ...values,
        });
      } else {
        await txn.update(
          'tiffin_providers',
          values,
          where: 'id = ?',
          whereArgs: [existing.first['id']],
        );
      }
    });
  }

  Future<String> createPeriod({
    required String start,
    required String end,
    required int allocation,
  }) async {
    final db = await _dbHelper.database;
    return db.transaction((txn) async {
      final config = await _requireConfig(txn);
      final error =
          validateAllocation(allocation) ??
          validatePeriod(start, end, config.periods);
      if (error != null) throw TiffinException(error);
      final id = _uuid.v4();
      final now = _nowMs;
      final policy = config.policy;
      await txn.insert(
        'tiffin_periods',
        TiffinPeriodRow(
          id: id,
          providerId: config.provider.id,
          startDate: start,
          endDate: end,
          allocation: allocation,
          policyType: policyTypeName(policy.type),
          policyValue: policy.value,
          createdAt: now,
          updatedAt: now,
        ).toMap(),
      );
      await _insertLedger(
        txn,
        config.provider.id,
        id,
        LedgerType.grant,
        allocation,
      );
      await _reconcile(txn);
      return id;
    });
  }

  Future<void> updatePeriod(
    String id, {
    String? start,
    String? end,
    int? allocation,
  }) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final config = await _requireConfig(txn);
      final old = config.periods.where((p) => p.id == id).firstOrNull;
      if (old == null) throw const TiffinException('Period not found.');
      final newStart = start ?? old.start;
      final newEnd = end ?? old.end;
      final newAlloc = allocation ?? old.allocation;
      final error =
          validateAllocation(newAlloc) ??
          validatePeriod(newStart, newEnd, config.periods, editingId: id);
      if (error != null) throw TiffinException(error);

      final outside =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM tiffin_meal_entries '
              'WHERE period_id = ? AND (entry_date < ? OR entry_date > ?)',
              [id, newStart, newEnd],
            ),
          ) ??
          0;
      if (outside > 0) {
        throw TiffinException(
          '$outside recorded meal${outside == 1 ? '' : 's'} would fall outside '
          'these dates. Delete or move them first.',
        );
      }

      await txn.update(
        'tiffin_periods',
        {
          'start_date': newStart,
          'end_date': newEnd,
          'allocation': newAlloc,
          'updated_at': _nowMs,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (newAlloc != old.allocation) {
        await _insertLedger(
          txn,
          config.provider.id,
          id,
          LedgerType.adjust,
          newAlloc - old.allocation,
        );
      }
      await _reconcile(txn);
    });
  }

  Future<int> countEntriesInPeriod(String id) async {
    final db = await _dbHelper.database;
    return Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM tiffin_meal_entries WHERE period_id = ?',
            [id],
          ),
        ) ??
        0;
  }

  /// Deletes the period with its entries, ledger rows and bulk records in one
  /// transaction, then recalculates carry-forward for the remaining periods.
  Future<void> deletePeriod(String id) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final exists = await txn.query(
        'tiffin_periods',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [id],
      );
      if (exists.isEmpty) throw const TiffinException('Period not found.');
      final bulkIds = (await txn.query(
        'tiffin_bulk_changes',
        columns: ['bulk_id'],
        where: 'period_id = ?',
        whereArgs: [id],
        distinct: true,
      )).map((r) => r['bulk_id'] as String).toList();

      await txn.delete(
        'tiffin_bulk_changes',
        where: 'period_id = ?',
        whereArgs: [id],
      );
      for (final b in bulkIds) {
        // Drop the operation only when no other period still has changes in it.
        await txn.delete(
          'tiffin_bulk_operations',
          where: 'id = ? AND NOT EXISTS (SELECT 1 FROM tiffin_bulk_changes WHERE bulk_id = ?)',
          whereArgs: [b, b],
        );
      }
      await txn.delete(
        'tiffin_credit_ledger',
        where: 'period_id = ?',
        whereArgs: [id],
      );
      await txn.delete(
        'tiffin_meal_entries',
        where: 'period_id = ?',
        whereArgs: [id],
      );
      await txn.delete('tiffin_periods', where: 'id = ?', whereArgs: [id]);
      await _reconcile(txn);
    });
  }

  /// Saves the weekday schedule as a version effective from [effectiveFrom].
  /// An existing version with that date has its slots replaced.
  Future<void> saveSchedule({
    required String effectiveFrom,
    required Map<int, List<SlotInput>> byWeekday,
  }) async {
    try {
      parseIsoDate(effectiveFrom);
    } on FormatException {
      throw const TiffinException('Enter a valid effective date.');
    }
    final error = validateSlots(byWeekday);
    if (error != null) throw TiffinException(error);

    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final config = await _requireConfig(txn);
      final now = _nowMs;
      final existing = await txn.query(
        'tiffin_schedule_versions',
        columns: ['id'],
        where: 'provider_id = ? AND effective_from = ?',
        whereArgs: [config.provider.id, effectiveFrom],
      );
      final String versionId;
      if (existing.isEmpty) {
        versionId = _uuid.v4();
        await txn.insert(
          'tiffin_schedule_versions',
          TiffinVersionRow(
            id: versionId,
            providerId: config.provider.id,
            effectiveFrom: effectiveFrom,
            createdAt: now,
          ).toMap(),
        );
      } else {
        versionId = existing.first['id'] as String;
        await txn.delete(
          'tiffin_meal_slots',
          where: 'version_id = ?',
          whereArgs: [versionId],
        );
      }
      for (final entry in byWeekday.entries) {
        for (var i = 0; i < entry.value.length; i++) {
          final s = entry.value[i];
          final name = s.name.trim();
          await txn.insert(
            'tiffin_meal_slots',
            TiffinSlotRow(
              id: _uuid.v4(),
              versionId: versionId,
              weekday: entry.key,
              name: name,
              slotKey: name.toLowerCase(),
              scheduledMinutes: s.minutes,
              isEnabled: s.enabled,
              sortOrder: i,
            ).toMap(),
          );
        }
      }
    });
  }

  // ---------------------------------------------------------------- Tracking

  /// Entries for [yearMonth] ('YYYY-MM'), ledger totals per period and meal
  /// status counts per period, read in one consistent snapshot.
  Future<MonthSnapshot> loadMonth(String yearMonth) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(yearMonth)) {
      throw const TiffinException('Invalid month.');
    }
    final db = await _dbHelper.database;
    return db.transaction((txn) async {
      final config = await _loadConfig(txn);
      if (config == null) {
        return const MonthSnapshot(
          config: null,
          entries: [],
          totals: {},
          statusCounts: {},
        );
      }
      final entries = (await txn.query(
        'tiffin_meal_entries',
        where: 'entry_date >= ? AND entry_date <= ?',
        whereArgs: ['$yearMonth-01', '$yearMonth-31'],
        orderBy: 'entry_date ASC, scheduled_minutes ASC, slot_key ASC',
      )).map((m) => _toMealEntry(TiffinEntryRow.fromMap(m))).toList();

      final byPeriod = <String, List<LedgerRow>>{};
      for (final r in await txn.rawQuery(
        'SELECT period_id, entry_type, SUM(amount) AS s FROM tiffin_credit_ledger '
        'GROUP BY period_id, entry_type',
      )) {
        final type = _ledgerNames.entries
            .firstWhere((e) => e.value == r['entry_type'])
            .key;
        (byPeriod[r['period_id'] as String] ??= []).add(
          LedgerRow(
            periodId: r['period_id'] as String,
            type: type,
            amount: (r['s'] as num).toInt(),
            date: '',
          ),
        );
      }
      final counts = <String, Map<MealStatus, int>>{};
      for (final r in await txn.rawQuery(
        'SELECT period_id, status, COUNT(*) AS c FROM tiffin_meal_entries GROUP BY period_id, status',
      )) {
        (counts[r['period_id'] as String] ??= {})[MealStatus.values.byName(
          r['status'] as String,
        )] = (r['c'] as num)
            .toInt();
      }
      return MonthSnapshot(
        config: config,
        entries: entries,
        totals: {for (final e in byPeriod.entries) e.key: totalsOf(e.value)},
        statusCounts: counts,
      );
    });
  }

  /// Sets the status of the meal in [slotKey] on [date], creating the entry
  /// from the effective schedule when none exists. A non-null [reason]
  /// replaces the stored reason; use [setReason] to clear it.
  Future<void> setMealStatus({
    required String date,
    required String slotKey,
    required MealStatus status,
    int? actualMinutes,
    String? reason,
    bool clearRememberedTime = false,
  }) async {
    try {
      parseIsoDate(date);
    } on FormatException {
      throw const TiffinException('Enter a valid date.');
    }
    final reasonError = validateReason(reason);
    if (reasonError != null) throw TiffinException(reasonError);
    if (actualMinutes != null && (actualMinutes < 0 || actualMinutes > 1439)) {
      throw const TiffinException('Enter a valid time.');
    }
    final today = _today;
    if (status == MealStatus.taken && date.compareTo(today) > 0) {
      throw const TiffinException('Future meals cannot be marked Taken.');
    }

    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final config = await _requireConfig(txn);
      final period = config.periods
          .where(
            (p) => p.start.compareTo(date) <= 0 && p.end.compareTo(date) >= 0,
          )
          .firstOrNull;
      if (period == null) {
        throw const TiffinException('No subscription covers this date.');
      }
      final existingMaps = await txn.query(
        'tiffin_meal_entries',
        where: 'provider_id = ? AND entry_date = ? AND slot_key = ?',
        whereArgs: [config.provider.id, date, slotKey],
      );
      final existing = existingMaps.isEmpty
          ? null
          : TiffinEntryRow.fromMap(existingMaps.first);

      SlotDef? slot;
      if (existing == null) {
        slot = slotsFor(
          config.versions,
          date,
        ).where((s) => s.key == slotKey).firstOrNull;
        if (slot == null) {
          throw const TiffinException(
            'This meal is not in the schedule for that date.',
          );
        }
      }

      var minutes = actualMinutes;
      if (status == MealStatus.taken && existing?.status != 'taken') {
        if (minutes == null) {
          if (date != today) {
            throw const TiffinException('Enter the time the meal was taken.');
          }
          final n = _now();
          minutes = n.hour * 60 + n.minute;
        }
      }

      await _applyTransition(
        txn,
        config.provider.id,
        existing,
        StatusRequest(
          status: status,
          actualMinutes: minutes,
          reason: reason?.trim(),
          replaceReason: reason != null,
          clearRememberedTime: clearRememberedTime,
          newId: _uuid.v4(),
          providerId: config.provider.id,
          periodId: period.id,
          date: date,
          slotName: slot?.name,
          slotKey: slotKey,
          scheduledMinutes: slot?.minutes,
        ),
      );
      await _reconcile(txn);
    });
  }

  /// Changes the recorded time of a Taken meal.
  Future<void> setActualTime({
    required String entryId,
    required int minutes,
  }) async {
    if (minutes < 0 || minutes > 1439) {
      throw const TiffinException('Enter a valid time.');
    }
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final existing = await _requireEntry(txn, entryId);
      if (existing.status != 'taken') {
        throw const TiffinException('Only a taken meal has a recorded time.');
      }
      await _applyTransition(
        txn,
        existing.providerId,
        existing,
        StatusRequest(status: MealStatus.taken, actualMinutes: minutes),
      );
      await _reconcile(txn);
    });
  }

  /// Sets or clears (null or blank) the reason without touching status or time.
  Future<void> setReason({
    required String entryId,
    required String? reason,
  }) async {
    final error = validateReason(reason);
    if (error != null) throw TiffinException(error);
    final trimmed = reason?.trim();
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final existing = await _requireEntry(txn, entryId);
      await _applyTransition(
        txn,
        existing.providerId,
        existing,
        StatusRequest(
          status: MealStatus.values.byName(existing.status),
          reason: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
          replaceReason: true,
        ),
      );
      await _reconcile(txn);
    });
  }

  Future<TiffinEntryRow> _requireEntry(DatabaseExecutor db, String id) async {
    final maps = await db.query(
      'tiffin_meal_entries',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) throw const TiffinException('Meal not found.');
    return TiffinEntryRow.fromMap(maps.first);
  }

  /// Runs [transitionEntry], upserts the entry and appends its ledger rows.
  Future<void> _applyTransition(
    DatabaseExecutor txn,
    String providerId,
    TiffinEntryRow? existing,
    StatusRequest req,
  ) async {
    final net = existing == null
        ? 0
        : Sqflite.firstIntValue(
                await txn.rawQuery(
                  "SELECT COALESCE(SUM(amount), 0) FROM tiffin_credit_ledger "
                  "WHERE entry_id = ? AND entry_type IN ('consume', 'restore')",
                  [existing.id],
                ),
              ) ??
              0;
    final now = _nowMs;
    final t = transitionEntry(
      existing == null ? null : _toMealEntry(existing),
      req,
      nowMs: now,
      today: _today,
      netConsume: net,
    );
    final e = t.next;
    final row = TiffinEntryRow(
      id: e.id,
      providerId: e.providerId,
      periodId: e.periodId,
      entryDate: e.date,
      slotName: e.slotName,
      slotKey: e.slotKey,
      scheduledMinutes: e.scheduledMinutes,
      status: e.status.name,
      actualMinutes: e.actualMinutes,
      rememberedActualMinutes: e.rememberedActualMinutes,
      reason: e.reason,
      statusChangedAt: e.statusChangedAt,
      revision: e.revision,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    ).toMap();
    if (existing == null) {
      await txn.insert('tiffin_meal_entries', row);
    } else {
      row.remove('id');
      row.remove('created_at');
      await txn.update(
        'tiffin_meal_entries',
        row,
        where: 'id = ?',
        whereArgs: [e.id],
      );
    }
    for (final r in t.rows) {
      await _insertLedger(
        txn,
        providerId,
        r.periodId,
        r.type,
        r.amount,
        entryId: r.entryId,
      );
    }
  }

  MealEntry _toMealEntry(TiffinEntryRow r) => MealEntry(
    id: r.id,
    providerId: r.providerId,
    periodId: r.periodId,
    date: r.entryDate,
    slotName: r.slotName,
    slotKey: r.slotKey,
    scheduledMinutes: r.scheduledMinutes,
    status: MealStatus.values.byName(r.status),
    actualMinutes: r.actualMinutes,
    rememberedActualMinutes: r.rememberedActualMinutes,
    reason: r.reason,
    statusChangedAt: r.statusChangedAt,
    revision: r.revision,
  );

  // ---------------------------------------------------------------- Bulk skip

  /// Plans a bulk skip without writing anything.
  Future<BulkPlan> previewBulkSkip({
    required String start,
    required String end,
    required BulkScope scope,
  }) async {
    final error = validateBulkRange(start, end);
    if (error != null) throw TiffinException(error);
    final db = await _dbHelper.database;
    return db.transaction((txn) async {
      final config = await _requireConfig(txn);
      final entries = (await txn.query(
        'tiffin_meal_entries',
        where: 'entry_date >= ? AND entry_date <= ?',
        whereArgs: [start, end],
      )).map((m) => _toMealEntry(TiffinEntryRow.fromMap(m))).toList();
      return planBulkSkip(
        start: start,
        end: end,
        scope: scope,
        versions: config.versions,
        periods: config.periods,
        existing: entries,
      );
    });
  }

  /// Sets every planned meal to Skipped in one transaction and returns the bulk
  /// operation id. Taken meals change only when [overwriteTaken] is true.
  Future<String> applyBulkSkip({
    required BulkPlan plan,
    required bool overwriteTaken,
    required String start,
    required String end,
    required BulkScope scope,
    String? reason,
  }) async {
    final reasonError = validateReason(reason);
    if (reasonError != null) throw TiffinException(reasonError);
    final trimmed = reason?.trim();
    final bulkReason = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    final db = await _dbHelper.database;
    return db.transaction((txn) async {
      final config = await _requireConfig(txn);
      final bulkId = _uuid.v4();
      final changes = <TiffinBulkChangeRow>[];
      await txn.insert(
        'tiffin_bulk_operations',
        TiffinBulkRow(
          id: bulkId,
          providerId: config.provider.id,
          startDate: start,
          endDate: end,
          scopeType: scope.type == BulkScopeType.all ? 'all' : 'slots',
          scopeSlotKeys: scope.type == BulkScopeType.all
              ? null
              : (scope.slotKeys.toList()..sort()),
          reason: bulkReason,
          affectedCount: 0,
          createdAt: _nowMs,
        ).toMap(),
      );
      for (final c in plan.changes) {
        // Re-read inside the transaction so a stale plan cannot overwrite newer edits.
        final maps = await txn.query(
          'tiffin_meal_entries',
          where: 'provider_id = ? AND entry_date = ? AND slot_key = ?',
          whereArgs: [config.provider.id, c.date, c.slotKey],
        );
        final existing = maps.isEmpty
            ? null
            : TiffinEntryRow.fromMap(maps.first);
        if (existing?.status == 'skipped') continue;
        if (existing?.status == 'taken' && !overwriteTaken) continue;
        final id = existing?.id ?? _uuid.v4();
        await _applyTransition(
          txn,
          config.provider.id,
          existing,
          StatusRequest(
            status: MealStatus.skipped,
            reason: bulkReason,
            replaceReason: bulkReason != null,
            newId: id,
            providerId: config.provider.id,
            periodId: c.periodId,
            date: c.date,
            slotName: c.slotName,
            slotKey: c.slotKey,
            scheduledMinutes: c.scheduledMinutes,
          ),
        );
        final after = await _requireEntry(txn, id);
        changes.add(
          TiffinBulkChangeRow(
            bulkId: bulkId,
            entryId: id,
            periodId: after.periodId,
            existedBefore: existing != null,
            prevStatus: existing?.status,
            prevActualMinutes: existing?.actualMinutes,
            prevRememberedMinutes: existing?.rememberedActualMinutes,
            prevReason: existing?.reason,
            revisionAfter: after.revision,
          ),
        );
      }
      for (final ch in changes) {
        await txn.insert('tiffin_bulk_changes', ch.toMap());
      }
      await txn.update(
        'tiffin_bulk_operations',
        {'affected_count': changes.length},
        where: 'id = ?',
        whereArgs: [bulkId],
      );
      await _reconcile(txn);
      return bulkId;
    });
  }

  /// Reverts a bulk skip. Entries edited since (revision differs) stay as they are.
  Future<UndoResult> undoBulk(String bulkId) async {
    final db = await _dbHelper.database;
    return db.transaction((txn) async {
      final ops = await txn.query(
        'tiffin_bulk_operations',
        where: 'id = ?',
        whereArgs: [bulkId],
      );
      if (ops.isEmpty) throw const TiffinException('Bulk skip not found.');
      if (ops.first['undone_at'] != null) {
        throw const TiffinException('This bulk skip was already undone.');
      }
      final changes = (await txn.query(
        'tiffin_bulk_changes',
        where: 'bulk_id = ?',
        whereArgs: [bulkId],
      )).map(TiffinBulkChangeRow.fromMap).toList();

      var restored = 0, left = 0;
      for (final ch in changes) {
        final maps = await txn.query(
          'tiffin_meal_entries',
          where: 'id = ?',
          whereArgs: [ch.entryId],
        );
        if (maps.isEmpty) {
          left++;
          continue;
        }
        final current = TiffinEntryRow.fromMap(maps.first);
        if (current.revision != ch.revisionAfter) {
          left++;
          continue;
        }
        if (!ch.existedBefore) {
          await txn.delete(
            'tiffin_meal_entries',
            where: 'id = ?',
            whereArgs: [ch.entryId],
          );
        } else {
          final prev = MealStatus.values.byName(ch.prevStatus!);
          await _applyTransition(
            txn,
            current.providerId,
            current,
            StatusRequest(
              status: prev,
              actualMinutes: ch.prevActualMinutes,
              reason: ch.prevReason,
              replaceReason: true,
            ),
          );
          // transitionEntry derives the remembered time; put back the stored one.
          await txn.update(
            'tiffin_meal_entries',
            {'remembered_actual_minutes': ch.prevRememberedMinutes},
            where: 'id = ?',
            whereArgs: [ch.entryId],
          );
        }
        restored++;
      }
      await txn.update(
        'tiffin_bulk_operations',
        {'undone_at': _nowMs},
        where: 'id = ?',
        whereArgs: [bulkId],
      );
      await _reconcile(txn);
      return UndoResult(restored: restored, leftUnchanged: left);
    });
  }

  // ---------------------------------------------------------------- History

  /// One page of entries, newest first, ordered by (entry_date, id) descending.
  /// Pass the last entry of the previous page as [after] for the next page.
  Future<List<MealEntry>> historyPage({
    required HistoryFilter filter,
    required int limit,
    MealEntry? after,
  }) async {
    if (limit < 1) throw const TiffinException('Invalid page size.');
    final month = filter.month;
    if (month != null && !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw const TiffinException('Invalid month.');
    }
    final where = <String>[];
    final args = <Object?>[];
    if (month != null) {
      where.add('entry_date >= ? AND entry_date <= ?');
      args.addAll(['$month-01', '$month-31']);
    }
    if (filter.start != null) {
      where.add('entry_date >= ?');
      args.add(filter.start);
    }
    if (filter.end != null) {
      where.add('entry_date <= ?');
      args.add(filter.end);
    }
    if (filter.status != null) {
      where.add('status = ?');
      args.add(filter.status!.name);
    }
    if (filter.slotKey != null) {
      where.add('slot_key = ?');
      args.add(filter.slotKey);
    }
    if (after != null) {
      where.add('(entry_date < ? OR (entry_date = ? AND id < ?))');
      args.addAll([after.date, after.date, after.id]);
    }
    final db = await _dbHelper.database;
    final maps = await db.query(
      'tiffin_meal_entries',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args,
      orderBy: 'entry_date DESC, id DESC',
      limit: limit,
    );
    return maps.map((m) => _toMealEntry(TiffinEntryRow.fromMap(m))).toList();
  }

  /// Bulk skip operations, newest first.
  Future<List<BulkOperationRow>> bulkOperations() async {
    final db = await _dbHelper.database;
    final maps = await db.query(
      'tiffin_bulk_operations',
      orderBy: 'created_at DESC, id DESC',
    );
    return maps.map(TiffinBulkRow.fromMap).toList();
  }

  Future<TiffinConfig> _requireConfig(DatabaseExecutor db) async {
    final config = await _loadConfig(db);
    if (config == null) throw const TiffinException('Set up a provider first.');
    return config;
  }

  Future<void> _insertLedger(
    DatabaseExecutor db,
    String providerId,
    String periodId,
    LedgerType type,
    int amount, {
    String? entryId,
  }) {
    return db.insert(
      'tiffin_credit_ledger',
      TiffinLedgerRow(
        id: _uuid.v4(),
        providerId: providerId,
        periodId: periodId,
        entryId: entryId,
        entryType: ledgerTypeName(type),
        amount: amount,
        ledgerDate: _today,
        createdAt: _nowMs,
      ).toMap(),
    );
  }

  /// Appends the carry-in, carry-out and expire rows needed to make every
  /// period match [planCarry]. Appends nothing when they already match.
  /// shortcut: assumes one provider, as the app creates only one.
  Future<void> _reconcile(DatabaseExecutor txn) async {
    final periods = await _periodRows(txn);
    if (periods.isEmpty) return;
    final sums = <String, Map<String, int>>{};
    final rows = await txn.rawQuery(
      'SELECT period_id, entry_type, SUM(amount) AS s FROM tiffin_credit_ledger '
      'GROUP BY period_id, entry_type',
    );
    for (final r in rows) {
      (sums[r['period_id'] as String] ??= {})[r['entry_type'] as String] =
          (r['s'] as num).toInt();
    }
    int sum(String period, String type) => sums[period]?[type] ?? 0;

    final facts = [
      for (final p in periods)
        PeriodFacts(
          id: p.id,
          start: p.startDate,
          end: p.endDate,
          policy: policyFromColumns(p.policyType, p.policyValue),
          baseCredits:
              sum(p.id, 'grant') +
              sum(p.id, 'adjust') +
              sum(p.id, 'consume') +
              sum(p.id, 'restore'),
        ),
    ];
    final plan = planCarry(facts, _today);

    for (var k = 0; k < periods.length; k++) {
      final p = periods[k];
      final targets = {
        'carry_in': plan.carryIn[p.id] ?? 0,
        'carry_out': k + 1 < periods.length
            ? -(plan.carryIn[periods[k + 1].id] ?? 0)
            : 0,
        'expire': -(plan.expire[p.id] ?? 0),
      };
      for (final t in targets.entries) {
        final diff = t.value - sum(p.id, t.key);
        if (diff == 0) continue;
        await _insertLedger(
          txn,
          p.providerId,
          p.id,
          _ledgerNames.entries.firstWhere((e) => e.value == t.key).key,
          diff,
        );
      }
    }
  }
}
