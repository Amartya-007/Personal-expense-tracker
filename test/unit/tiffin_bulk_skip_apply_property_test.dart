// Feature: tiffin-tracker, Property 14: Bulk skip application
// **Validates: Requirements 8.6, 8.7, 8.8, 8.9**
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/bulk_skip_planner.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;

import '../support/tiffin_test_support.dart';

const _period = Period(
  id: 'per1',
  start: '2025-01-01',
  end: '2025-12-31',
  allocation: 500,
  policy: CreditPolicy(CreditPolicyType.carryAll),
);

final _version = ScheduleVersion(
  id: 'v0',
  effectiveFrom: '2024-01-01',
  slotsByWeekday: {
    for (var d = 1; d <= 7; d++)
      d: [
        for (var i = 0; i < defaultSlotKeys.length; i++)
          SlotDef(
            name: defaultSlotKeys[i],
            key: defaultSlotKeys[i],
            minutes: 480 + i * 240,
            sortOrder: i,
          ),
      ],
  },
);

const _reason = 'Holiday';

class _Params {
  const _Params(this.startOffset, this.length, this.allSlots, this.overwrite);

  final int startOffset;
  final int length;
  final bool allSlots;
  final bool overwrite;

  @override
  String toString() =>
      '_Params($startOffset, $length, all=$allSlots, '
      'overwrite=$overwrite)';
}

Future<Map<String, Map<String, Object?>>> _entries(dynamic db) async {
  final snap = await snapshotTables(db, ['tiffin_meal_entries']);
  return {
    for (final r in snap['tiffin_meal_entries']!)
      '${r['entry_date']}|${r['slot_key']}': r,
  };
}

Future<int> _balance(dynamic db) async => (Sqflite.firstIntValue(
  await db.rawQuery(
    'SELECT COALESCE(SUM(amount), 0) FROM tiffin_credit_ledger '
    'WHERE period_id = ?',
    [_period.id],
  ),
))!;

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Glados2(
    any.mealActions(),
    any.combine4<int, int, bool, bool, _Params>(
      any.intInRange(0, 90),
      any.intInRange(0, 20),
      any.bool,
      any.bool,
      _Params.new,
    ),
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'changed meals are Skipped, balance and other meals follow the rules',
    (actions, p) async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period], versions: [_version]);
      final repo = TiffinRepository(now: TestClock().call);
      for (final a in actions) {
        await repo.setMealStatus(
          date: a.date,
          slotKey: a.slotKey,
          status: a.status,
          actualMinutes: a.status == MealStatus.taken
              ? (a.minutes ?? 600)
              : null,
        );
      }

      final start = addDays('2025-01-01', p.startOffset);
      final end = addDays(start, p.length);
      final scope = p.allSlots
          ? const BulkScope(type: BulkScopeType.all)
          : const BulkScope(
              type: BulkScopeType.slots,
              slotKeys: {'breakfast', 'dinner'},
            );

      final before = await _entries(db);
      final balanceBefore = await _balance(db);
      final plan = await repo.previewBulkSkip(
        start: start,
        end: end,
        scope: scope,
      );
      await repo.applyBulkSkip(
        plan: plan,
        overwriteTaken: p.overwrite,
        start: start,
        end: end,
        scope: scope,
        reason: _reason,
      );
      final after = await _entries(db);

      final planned = {for (final c in plan.changes) '${c.date}|${c.slotKey}'};
      final taken = {
        for (final c in plan.takenToOverwrite) '${c.date}|${c.slotKey}',
      };
      var overwritten = 0;

      for (final key in planned) {
        if (taken.contains(key) && !p.overwrite) {
          expect(after[key], equals(before[key]));
        } else {
          expect(after[key]!['status'], 'skipped');
          expect(after[key]!['reason'], _reason);
          if (taken.contains(key)) overwritten++;
        }
      }
      for (final key in {...before.keys, ...after.keys}) {
        if (!planned.contains(key)) expect(after[key], equals(before[key]));
      }
      expect(await _balance(db), balanceBefore + overwritten);
      expect(overwritten, p.overwrite ? taken.length : 0);
    },
  );
}
