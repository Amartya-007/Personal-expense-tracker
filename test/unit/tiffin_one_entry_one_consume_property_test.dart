// Feature: tiffin-tracker, Property 7: One entry and one active consume per meal
// **Validates: Requirements 6.9, 6.10, 9.7, 12.7**
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

const _period = Period(
  id: 'per1',
  start: '2025-01-01',
  end: '2025-12-31',
  allocation: 3,
  policy: CreditPolicy(CreditPolicyType.carryAll),
);

// Every weekday has all three default slots.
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

void main() {
  tearDownAll(closeTiffinTestDatabase);

  // Clock is 2025-06-15; the action window (2025-01-01 + up to 124 days) is in the past.
  Glados(any.mealActions()).test(
    'one entry per meal and ledger sum is 0 unless Taken, then -1',
    (actions) async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period], versions: [_version]);
      final repo = TiffinRepository(now: TestClock().call);

      for (final a in actions) {
        await repo.setMealStatus(
          date: a.date,
          slotKey: a.slotKey,
          status: a.status,
          actualMinutes: a.status == MealStatus.taken ? (a.minutes ?? 600) : null,
        );
      }

      final entries = await db.query('tiffin_meal_entries');
      final keys = {
        for (final e in entries)
          '${e['provider_id']}|${e['entry_date']}|${e['slot_key']}',
      };
      expect(keys.length, entries.length);

      for (final e in entries) {
        final date = e['entry_date']! as String;
        expect(e['period_id'], 'per1');
        expect(
          date.compareTo(_period.start) >= 0 && date.compareTo(_period.end) <= 0,
          isTrue,
        );
        final sum = await db.rawQuery(
          "SELECT COALESCE(SUM(amount), 0) AS s FROM tiffin_credit_ledger "
          "WHERE entry_id = ? AND entry_type IN ('consume', 'restore')",
          [e['id']],
        );
        expect(sum.first['s'], e['status'] == 'taken' ? -1 : 0);
      }
    },
  );
}
