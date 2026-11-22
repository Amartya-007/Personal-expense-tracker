// Feature: tiffin-tracker, Property 17: Historical recalculation
// **Validates: Requirements 9.10, 10.11**
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/carry_policy.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

// Three periods with gaps; the clock is 2025-06-15.
const _spans = [
  ('2025-01-01', '2025-02-15', 5),
  ('2025-02-20', '2025-03-31', 4),
  ('2025-04-05', '2025-12-31', 3),
];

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

int _periodIndex(String date) => _spans.indexWhere(
  (s) => date.compareTo(s.$1) >= 0 && date.compareTo(s.$2) <= 0,
);

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Glados2(
    any.mealActions(),
    any.listWithLength(3, any.creditPolicy),
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'ledger matches planCarry from scratch and reconcile is idempotent',
    (actions, policies) async {
      final db = await openTiffinTestDatabase();
      final periods = [
        for (var i = 0; i < _spans.length; i++)
          Period(
            id: 'p$i',
            start: _spans[i].$1,
            end: _spans[i].$2,
            allocation: _spans[i].$3,
            policy: policies[i],
          ),
      ];
      await seedTiffin(db, periods: periods, versions: [_version]);
      final repo = TiffinRepository(now: TestClock().call);

      Future<List<Map<String, Object?>>> ledger() async =>
          (await snapshotTables(db, [
            'tiffin_credit_ledger',
          ]))['tiffin_credit_ledger']!;

      Future<int> sumOf(String period, String type) async {
        final r = await db.rawQuery(
          'SELECT COALESCE(SUM(amount), 0) AS s FROM tiffin_credit_ledger '
          'WHERE period_id = ? AND entry_type = ?',
          [period, type],
        );
        return (r.first['s']! as num).toInt();
      }

      // seedTiffin writes only grant rows. One no-op write runs _reconcile so
      // carry rows exist before the loop; otherwise the first edit appends
      // carry_in rows to earlier periods and trips the frozen check.
      await repo.setMealStatus(
        date: _spans[0].$1,
        slotKey: defaultSlotKeys[0],
        status: MealStatus.pending,
      );

      final applied = <MealAction>[];
      for (final a in actions) {
        final idx = _periodIndex(a.date);
        if (idx < 0) continue;
        final before = await ledger();
        await repo.setMealStatus(
          date: a.date,
          slotKey: a.slotKey,
          status: a.status,
          actualMinutes: a.status == MealStatus.taken
              ? (a.minutes ?? 600)
              : null,
        );
        applied.add(a);

        // Rows of earlier periods, other than carry-out and expire, are unchanged.
        final after = await ledger();
        final earlier = {for (var i = 0; i < idx; i++) 'p$i'};
        bool frozen(Map<String, Object?> r) =>
            earlier.contains(r['period_id']) &&
            r['entry_type'] != 'carry_out' &&
            r['entry_type'] != 'expire';
        expect(
          after.where(frozen).toList(),
          equals(before.where(frozen).toList()),
        );
      }
      if (applied.isEmpty) return;

      // Expected totals from scratch on the final entries.
      final facts = <PeriodFacts>[];
      for (final p in periods) {
        final taken =
            (await db.rawQuery(
                  "SELECT COUNT(*) AS c FROM tiffin_meal_entries "
                  "WHERE period_id = ? AND status = 'taken'",
                  [p.id],
                )).first['c']!
                as int;
        facts.add(
          PeriodFacts(
            id: p.id,
            start: p.start,
            end: p.end,
            policy: p.policy,
            baseCredits: p.allocation - taken,
          ),
        );
      }
      final plan = planCarry(facts, '2025-06-15');
      for (var k = 0; k < periods.length; k++) {
        final id = periods[k].id;
        expect(await sumOf(id, 'carry_in'), plan.carryIn[id]);
        expect(
          await sumOf(id, 'carry_out'),
          k + 1 < periods.length ? -plan.carryIn[periods[k + 1].id]! : 0,
        );
        expect(await sumOf(id, 'expire'), -plan.expire[id]!);
      }

      // Reconciling again (same status on the last action) appends nothing.
      final snapshot = await ledger();
      final last = applied.last;
      await repo.setMealStatus(
        date: last.date,
        slotKey: last.slotKey,
        status: last.status,
        actualMinutes: last.status == MealStatus.taken
            ? (last.minutes ?? 600)
            : null,
      );
      expect(await ledger(), equals(snapshot));
    },
  );
}
