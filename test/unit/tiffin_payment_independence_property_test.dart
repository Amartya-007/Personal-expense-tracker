// Feature: tiffin-tracker, Property 20: Independence from payments
// **Validates: Requirements 9.8, 15.3, 15.4, 15.5**
import 'package:glados/glados.dart';
import 'package:mykhata/data/models/recurring_payment_model.dart';
import 'package:mykhata/data/repositories/recurring_payment_repository.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/bulk_skip_planner.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/tiffin_test_support.dart';

const _paymentTables = [
  'transactions',
  'accounts',
  'balance_adjustments',
  'recurring_payments',
];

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

const _paymentActions = ['Paid', 'Later', "Don't remind", 'Delete'];

/// Minimal payment data: one account, one category, one adjustment, one rule.
Future<void> _seedPayments(Database db) async {
  const t = 1735689600000; // 2025-01-01
  await db.insert('accounts', {
    'id': 'acc1',
    'name': 'Bank',
    'current_balance': 100000,
    'initial_balance': 100000,
    'is_active': 1,
    'is_primary': 0,
    'created_at': t,
    'updated_at': t,
  });
  await db.insert('categories', {
    'id': 'cat1',
    'name': 'Rent',
    'icon': 'home',
    'color': 0,
    'type': 'expense',
    'is_default': 0,
    'created_at': t,
  });
  await db.insert('balance_adjustments', {
    'id': 'adj1',
    'account_id': 'acc1',
    'previous_balance': 90000,
    'new_balance': 100000,
    'adjustment_amount': 10000,
    'reason': 'seed',
    'created_at': t,
  });
  await RecurringPaymentRepository().createRecurringPayment(
    RecurringPaymentModel(
      id: 'rule1',
      name: 'Rent',
      amount: 250.5,
      categoryId: 'cat1',
      accountId: 'acc1',
      paymentMethod: 'UPI',
      frequency: 'monthly',
      nextDueDate: DateTime(2025, 6, 1),
      createdAt: DateTime(2025),
    ),
  );
}

Future<void> _applyMeals(TiffinRepository repo, List<MealAction> actions) async {
  for (final a in actions) {
    await repo.setMealStatus(
      date: a.date,
      slotKey: a.slotKey,
      status: a.status,
      actualMinutes: a.status == MealStatus.taken ? (a.minutes ?? 600) : null,
    );
  }
}

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Glados3(
    any.mealActions(),
    any.combine3<int, int, int, List<int>>(
      any.intInRange(0, 90),
      any.intInRange(0, 20),
      any.intInRange(0, 100),
      (a, b, c) => [a, b, c],
    ),
    any.bool,
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'tiffin operations leave payment tables unchanged',
    (actions, p, overwrite) async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period], versions: [_version]);
      await _seedPayments(db);
      final repo = TiffinRepository(now: TestClock().call);

      final before = await snapshotTables(db, _paymentTables);

      await _applyMeals(repo, actions);

      final start = addDays('2025-01-01', p[0]);
      final end = addDays(start, p[1]);
      const scope = BulkScope(type: BulkScopeType.all);
      final plan = await repo.previewBulkSkip(
        start: start,
        end: end,
        scope: scope,
      );
      await repo.applyBulkSkip(
        plan: plan,
        overwriteTaken: overwrite,
        start: start,
        end: end,
        scope: scope,
      );
      await repo.updatePeriod(_period.id, allocation: p[2]);

      expect(await snapshotTables(db, _paymentTables), equals(before));
    },
  );

  Glados2(
    any.mealActions(),
    any.listWithLengthInRange(
      1,
      6,
      any.intInRange(0, _paymentActions.length),
    ),
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'recurring payment actions leave the tiffin tables unchanged',
    (actions, picks) async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period], versions: [_version]);
      await _seedPayments(db);
      final repo = TiffinRepository(now: TestClock().call);
      await _applyMeals(repo, actions);

      final before = await snapshotTables(db, allTiffinTables);

      final payments = RecurringPaymentRepository();
      for (final i in picks) {
        final rules = await payments.getAllRecurringPayments();
        if (rules.isEmpty) break; // rule was deleted
        await payments.processPaymentAction(rules.first, _paymentActions[i]);
      }

      expect(await snapshotTables(db, allTiffinTables), equals(before));
    },
  );
}
