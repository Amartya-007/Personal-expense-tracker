// Shared support for the tiffin tests: in-memory database, injectable clock,
// seeding, table snapshots and glados generators.
// glados re-exports package:test, which clashes with flutter_test names.
import 'package:flutter_test/flutter_test.dart' show TestWidgetsFlutterBinding;
import 'package:glados/glados.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// ── Database ────────────────────────────────────────────────────────────────

/// Points [DatabaseHelper] at a fresh in-memory database and returns it.
/// Call again to get another empty database (e.g. once per property iteration).
Future<Database> openTiffinTestDatabase() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  await DatabaseHelper.instance.close();
  DatabaseHelper.setCustomDatabasePath(inMemoryDatabasePath);
  return DatabaseHelper.instance.database;
}

Future<void> closeTiffinTestDatabase() async {
  await DatabaseHelper.instance.close();
  DatabaseHelper.setCustomDatabasePath(null);
}

// ── Clock ───────────────────────────────────────────────────────────────────

/// Fixed clock. Pass `clock.call` as the repository's `now`; set [time] to move it.
class TestClock {
  TestClock([DateTime? time]) : time = time ?? DateTime(2025, 6, 15, 12, 30);

  DateTime time;

  DateTime call() => time;
}

// ── Seeding ─────────────────────────────────────────────────────────────────

String policyTypeName(CreditPolicyType t) => switch (t) {
  CreditPolicyType.carryAll => 'carry_all',
  CreditPolicyType.carryCapped => 'carry_capped',
  CreditPolicyType.expireAfterDays => 'expire_after_days',
  CreditPolicyType.noCarry => 'no_carry',
};

/// Inserts one provider, its periods (each with its grant ledger row) and its
/// schedule versions with slots. Writes rows directly, so it does not depend
/// on the repository.
Future<void> seedTiffin(
  Database db, {
  String providerId = 'prov1',
  String name = 'Test Tiffin',
  CreditPolicy policy = const CreditPolicy(CreditPolicyType.carryAll),
  List<Period> periods = const [],
  List<ScheduleVersion> versions = const [],
  int createdAt = 0,
}) async {
  await db.transaction((txn) async {
    await txn.insert('tiffin_providers', {
      'id': providerId,
      'name': name,
      'policy_type': policyTypeName(policy.type),
      'policy_value': policy.value,
      'created_at': createdAt,
      'updated_at': createdAt,
    });
    for (final p in periods) {
      await txn.insert('tiffin_periods', {
        'id': p.id,
        'provider_id': providerId,
        'start_date': p.start,
        'end_date': p.end,
        'allocation': p.allocation,
        'policy_type': policyTypeName(p.policy.type),
        'policy_value': p.policy.value,
        'created_at': createdAt,
        'updated_at': createdAt,
      });
      await txn.insert('tiffin_credit_ledger', {
        'id': 'grant_${p.id}',
        'provider_id': providerId,
        'period_id': p.id,
        'entry_type': 'grant',
        'amount': p.allocation,
        'ledger_date': p.start,
        'created_at': createdAt,
      });
    }
    for (final v in versions) {
      await txn.insert('tiffin_schedule_versions', {
        'id': v.id,
        'provider_id': providerId,
        'effective_from': v.effectiveFrom,
        'created_at': createdAt,
      });
      for (final e in v.slotsByWeekday.entries) {
        for (final s in e.value) {
          await txn.insert('tiffin_meal_slots', {
            'id': '${v.id}_${e.key}_${s.key}',
            'version_id': v.id,
            'weekday': e.key,
            'name': s.name,
            'slot_key': s.key,
            'scheduled_minutes': s.minutes,
            'is_enabled': 1,
            'sort_order': s.sortOrder,
          });
        }
      }
    }
  });
}

// ── Snapshots ───────────────────────────────────────────────────────────────

/// `SELECT *` of each table, ordered by id (by rowid for tables without an
/// id column, such as tiffin_bulk_changes). Compare two snapshots with `equals`.
Future<Map<String, List<Map<String, Object?>>>> snapshotTables(
  DatabaseExecutor db,
  List<String> tables,
) async {
  final out = <String, List<Map<String, Object?>>>{};
  for (final t in tables) {
    final cols = await db.rawQuery('PRAGMA table_info($t)');
    final order = cols.any((c) => c['name'] == 'id') ? 'id' : 'rowid';
    // Copy rows: sqflite returns read-only maps, and copies compare cleanly.
    out[t] = [
      for (final r in await db.rawQuery('SELECT * FROM $t ORDER BY $order'))
        Map<String, Object?>.of(r),
    ];
  }
  return out;
}

const allTiffinTables = [
  'tiffin_providers',
  'tiffin_periods',
  'tiffin_schedule_versions',
  'tiffin_meal_slots',
  'tiffin_meal_entries',
  'tiffin_credit_ledger',
  'tiffin_bulk_operations',
  'tiffin_bulk_changes',
];

// ── Generators ──────────────────────────────────────────────────────────────

/// A meal action in a generated sequence. [minutes] is null when the action
/// carries no actual time.
class MealAction {
  const MealAction(this.date, this.slotKey, this.status, this.minutes);

  final String date;
  final String slotKey;
  final MealStatus status;
  final int? minutes;

  @override
  String toString() => 'MealAction($date, $slotKey, ${status.name}, $minutes)';
}

const defaultSlotKeys = ['breakfast', 'lunch', 'dinner'];

final _firstDay = DateTime.utc(2024, 1, 1);
final _daysIn2024To2027 = DateTime.utc(2028, 1, 1).difference(_firstDay).inDays;

extension TiffinAny on Any {
  /// ISO date between 2024-01-01 and 2027-12-31.
  Generator<String> get tiffinDate => intInRange(
    0,
    _daysIn2024To2027,
  ).map((n) => isoDate(_firstDay.add(Duration(days: n))));

  Generator<int> get dayMinutes => intInRange(0, 1440);

  /// 0 to 4 slots for one weekday, with distinct keys.
  Generator<List<SlotDef>> get weekdaySlots =>
      listWithLengthInRange(0, 5, dayMinutes).map(
        (mins) => [
          for (var i = 0; i < mins.length; i++)
            SlotDef(
              name: 'Meal $i',
              key: 'meal$i',
              minutes: mins[i],
              sortOrder: i,
            ),
        ],
      );

  /// 1 to 3 schedule versions with distinct effective dates, oldest first.
  /// Dates are de-duplicated after generation so shrinking stays valid.
  Generator<List<ScheduleVersion>> get scheduleVersions {
    final one =
        combine2<
          String,
          List<List<SlotDef>>,
          MapEntry<String, List<List<SlotDef>>>
        >(tiffinDate, listWithLength(7, weekdaySlots), MapEntry.new);
    return listWithLengthInRange(1, 4, one).map((raw) {
      final byDate = <String, List<List<SlotDef>>>{};
      for (final e in raw) {
        byDate.putIfAbsent(e.key, () => e.value);
      }
      final dates = byDate.keys.toList()..sort();
      return [
        for (var i = 0; i < dates.length; i++)
          ScheduleVersion(
            id: 'v$i',
            effectiveFrom: dates[i],
            slotsByWeekday: {
              for (var d = 1; d <= 7; d++)
                if (byDate[dates[i]]![d - 1].isNotEmpty)
                  d: byDate[dates[i]]![d - 1],
            },
          ),
      ];
    });
  }

  /// Allocation 0 to 9999.
  Generator<int> get allocation => intInRange(0, 10000);

  /// Credit policy of any type with a value inside its allowed range.
  Generator<CreditPolicy> get creditPolicy => oneOf<CreditPolicy>([
    always(const CreditPolicy(CreditPolicyType.carryAll)),
    always(const CreditPolicy(CreditPolicyType.noCarry)),
    intInRange(
      1,
      10000,
    ).map((v) => CreditPolicy(CreditPolicyType.carryCapped, v)),
    intInRange(
      1,
      3651,
    ).map((v) => CreditPolicy(CreditPolicyType.expireAfterDays, v)),
  ]);

  /// A meal entry on a random date and slot. Actual time is set only when Taken.
  Generator<MealEntry> get mealEntry =>
      combine4<String, int, MealStatus, int, MealEntry>(
        tiffinDate,
        intInRange(0, defaultSlotKeys.length),
        choose(MealStatus.values),
        dayMinutes,
        (date, slot, status, minutes) => MealEntry(
          id: 'e_${date}_${defaultSlotKeys[slot]}',
          providerId: 'prov1',
          periodId: 'per1',
          date: date,
          slotName: defaultSlotKeys[slot],
          slotKey: defaultSlotKeys[slot],
          scheduledMinutes: minutes,
          status: status,
          actualMinutes: status == MealStatus.taken ? minutes : null,
          statusChangedAt: 0,
          revision: 1,
        ),
      );

  /// 0 to 59 actions over a window of 3 to 4 months starting at [windowStart].
  Generator<List<MealAction>> mealActions({
    String windowStart = '2025-01-01',
    List<String> slotKeys = defaultSlotKeys,
  }) {
    return intInRange(90, 124).bind((windowDays) {
      final action = combine4<int, int, MealStatus, int?, MealAction>(
        intInRange(0, windowDays),
        intInRange(0, slotKeys.length),
        choose(MealStatus.values),
        dayMinutes.nullable,
        (day, slot, status, minutes) => MealAction(
          addDays(windowStart, day),
          slotKeys[slot],
          status,
          minutes,
        ),
      );
      return listWithLengthInRange(0, 60, action);
    });
  }
}
