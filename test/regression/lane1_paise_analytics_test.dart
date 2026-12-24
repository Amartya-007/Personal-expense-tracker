import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/budget_model.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/budget_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';
import 'package:mykhata/services/analytics/analytics_service.dart';

import 'lane1_db_test_support.dart';

void main() {
  late Future<void> Function() close;
  final range = (
    start: DateTime(2024, 5, 1),
    end: DateTime(2024, 5, 31, 23, 59, 59),
  );

  setUpAll(() async => close = await openTestDatabase('lane1_paise'));
  tearDownAll(() => close());

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    for (final t in ['budgets', 'transactions', 'categories', 'accounts']) {
      await db.delete(t);
    }
    await AccountRepository().createAccount(testAccount('acc', 'Bank', balance: 5000));
    await CategoryRepository().createCategory(testCategory('food', 'Food'));
  });

  Future<void> add(String id, String type, double amount, String? cat, int day) async {
    final d = DateTime(2024, 5, day, 12);
    await TransactionRepository().createTransaction(
      TransactionModel(
        id: id,
        type: type,
        amount: amount,
        description: id,
        categoryId: cat,
        paymentMethod: 'UPI',
        accountId: 'acc',
        date: d,
        createdAt: d,
        updatedAt: d,
      ),
    );
  }

  test('totals, breakdown and uncategorized spending add up, in rupees', () async {
    await add('i', 'income', 1000.10, null, 2);
    await add('e1', 'expense', 100.25, 'food', 3);
    await add('e2', 'expense', 50.50, null, 4);

    final s = await AnalyticsService().getAnalytics(startDate: range.start, endDate: range.end);
    expect(s.totalIncome, 1000.10);
    expect(s.totalExpense, 150.75);
    expect(s.netSavings, closeTo(849.35, 1e-9));
    expect(s.categoryBreakdown.map((c) => c.categoryName).toSet(), {'Food', 'Uncategorized'});
    expect(s.categoryBreakdown.fold<double>(0, (a, c) => a + c.totalAmount), closeTo(150.75, 1e-9));
    expect(s.categoryBreakdown.fold<double>(0, (a, c) => a + c.percentage), closeTo(1, 1e-9));
  });

  test('daily trend buckets sum to the expense total', () async {
    await add('e1', 'expense', 10.5, 'food', 1);
    await add('e2', 'expense', 20.25, 'food', 30);
    final trend = await AnalyticsService().getDailySpendingTrend(startDate: range.start, endDate: range.end);
    expect(trend.fold<double>(0, (a, b) => a + b), closeTo(30.75, 1e-9));
    expect(trend.first, 10.5);
    expect(trend.last, 20.25);
  });

  test('categorySpend and budget spent agree', () async {
    await add('e1', 'expense', 100.25, 'food', 3);
    await add('e2', 'expense', 49.75, 'food', 20);
    final spend = await AnalyticsService().categorySpend('food', [
      range,
      (start: DateTime(2024, 4, 1), end: DateTime(2024, 4, 30)),
    ]);
    expect(spend, [150.0, 0.0]);

    final now = DateTime.now();
    await BudgetRepository().createBudget(
      BudgetModel(
        id: 'b',
        categoryId: 'food',
        period: 'custom',
        amount: 500,
        startDate: range.start,
        endDate: range.end,
        createdAt: now,
      ),
    );
    final budgets = await BudgetRepository().getActiveBudgets();
    expect(budgets.single.spentAmount, 150.0);
  });

  test('reconcile matches after transactions and flags a direct edit gap', () async {
    await add('i', 'income', 10.10, null, 2);
    await add('e1', 'expense', 3.30, 'food', 3);
    final accounts = AccountRepository();
    expect((await accounts.reconcileAccount('acc')).isMatch, isTrue);

    final db = await DatabaseHelper.instance.database;
    await db.update('accounts', {'current_balance': 1}, where: 'id = ?', whereArgs: ['acc']);
    final broken = await accounts.reconcileAccount('acc');
    expect(broken.isMatch, isFalse);
    expect(await accounts.correctBalanceToLedger('acc', seenBalance: 0.01), isTrue);
    expect((await accounts.reconcileAccount('acc')).isMatch, isTrue);
  });
}
