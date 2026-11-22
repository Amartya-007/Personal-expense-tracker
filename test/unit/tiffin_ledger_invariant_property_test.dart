// Feature: tiffin-tracker, Property 6: Ledger invariant under status sequences
// **Validates: Requirements 6.2, 6.3, 6.4, 6.6, 6.7, 6.8, 6.11, 6.12, 9.2, 9.6, 9.9, 9.11, 16.1, 16.2, 17.12**
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

const _period = 'per1';

final _schedule = ScheduleVersion(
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

Future<Map<String, Map<String, Object?>>> _ledgerById(dynamic db) async {
  final snap = await snapshotTables(db, ['tiffin_credit_ledger']);
  return {for (final r in snap['tiffin_credit_ledger']!) r['id']! as String: r};
}

Future<int> _balance(dynamic db) async {
  final rows = await db.rawQuery(
    'SELECT COALESCE(SUM(amount), 0) AS s FROM tiffin_credit_ledger '
    'WHERE period_id = ?',
    [_period],
  );
  return (rows.first['s']! as num).toInt();
}

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Glados2(
    any.intInRange(0, 6),
    any.mealActions(),
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'balance is allocation minus Taken meals, ledger only appends',
    (allocation, actions) async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(
        db,
        periods: [
          Period(
            id: _period,
            start: '2024-01-01',
            end: '2027-12-31',
            allocation: allocation,
            policy: const CreditPolicy(CreditPolicyType.carryAll),
          ),
        ],
        versions: [_schedule],
      );
      final repo = TiffinRepository(now: TestClock().call);

      final finalStatus = <String, MealStatus>{};
      for (final a in actions) {
        final before = await _ledgerById(db);
        await repo.setMealStatus(
          date: a.date,
          slotKey: a.slotKey,
          status: a.status,
          actualMinutes: a.status == MealStatus.taken
              ? (a.minutes ?? 600)
              : null,
        );
        finalStatus['${a.date} ${a.slotKey}'] = a.status;

        final after = await _ledgerById(db);
        for (final e in before.entries) {
          expect(after[e.key], equals(e.value));
        }
        final taken = finalStatus.values
            .where((s) => s == MealStatus.taken)
            .length;
        expect(await _balance(db), allocation - taken);
      }
    },
  );
}
