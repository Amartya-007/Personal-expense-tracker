import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/budget_model.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/models/transaction_split_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/budget_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';

import '../regression/lane1_db_test_support.dart';

void main() {
  group('BudgetRepository.currentWindow', () {
    // Wednesday 2024-05-15.
    final now = DateTime(2024, 5, 15, 10);
    final stored = DateTime(2020, 1, 1);

    test('weekly runs Monday 00:00 to Sunday 23:59:59.999', () {
      final w = BudgetRepository.currentWindow(
        'weekly',
        stored,
        stored,
        now: now,
      );
      expect(w.start, DateTime(2024, 5, 13));
      expect(w.end, DateTime(2024, 5, 19, 23, 59, 59, 999));
    });

    test(
      'weekly on a Sunday still belongs to the week that began on Monday',
      () {
        final w = BudgetRepository.currentWindow(
          'weekly',
          stored,
          stored,
          now: DateTime(2024, 5, 19, 23, 59),
        );
        expect(w.start, DateTime(2024, 5, 13));
      },
    );

    test('weekly across a month boundary starts in the previous month', () {
      final w = BudgetRepository.currentWindow(
        'weekly',
        stored,
        stored,
        now: DateTime(2024, 6, 2),
      );
      expect(w.start, DateTime(2024, 5, 27));
      expect(w.end, DateTime(2024, 6, 2, 23, 59, 59, 999));
    });

    test('monthly handles a leap-year February and December', () {
      final feb = BudgetRepository.currentWindow(
        'monthly',
        stored,
        stored,
        now: DateTime(2024, 2, 10),
      );
      expect(feb.end, DateTime(2024, 2, 29, 23, 59, 59, 999));
      final dec = BudgetRepository.currentWindow(
        'monthly',
        stored,
        stored,
        now: DateTime(2024, 12, 31),
      );
      expect(dec.start, DateTime(2024, 12, 1));
      expect(dec.end, DateTime(2024, 12, 31, 23, 59, 59, 999));
    });

    test(
      'yearly covers the calendar year and custom keeps the stored range',
      () {
        final y = BudgetRepository.currentWindow(
          'yearly',
          stored,
          stored,
          now: now,
        );
        expect(y.start, DateTime(2024));
        expect(y.end, DateTime(2024, 12, 31, 23, 59, 59, 999));
        final end = DateTime(2020, 2, 1);
        final c = BudgetRepository.currentWindow(
          'custom',
          stored,
          end,
          now: now,
        );
        expect((c.start, c.end), (stored, end));
      },
    );
  });

  group('BudgetRepository against a real database', () {
    late Future<void> Function() close;
    final repo = BudgetRepository();
    final txRepo = TransactionRepository();
    // A custom budget keeps its stored range, so the boundaries are exact.
    final winStart = DateTime(2024, 5, 10);
    final winEnd = DateTime(2024, 5, 20, 23, 59, 59, 999);

    setUpAll(() async => close = await openTestDatabase('budget_repo'));
    tearDownAll(() => close());

    setUp(() async {
      final db = await DatabaseHelper.instance.database;
      for (final t in [
        'budgets',
        'transaction_splits',
        'transactions',
        'categories',
        'accounts',
      ]) {
        await db.delete(t);
      }
      await AccountRepository().createAccount(
        testAccount('acc', 'Bank', balance: 100000),
      );
      await AccountRepository().createAccount(
        testAccount('acc2', 'Savings', balance: 0),
      );
      await CategoryRepository().createCategory(testCategory('food', 'Food'));
      await CategoryRepository().createCategory(testCategory('fuel', 'Fuel'));
    });

    Future<void> add(
      String id,
      double amount, {
      String type = 'expense',
      String? cat = 'food',
      DateTime? date,
      List<TransactionSplitModel> splits = const [],
    }) async {
      final d = date ?? DateTime(2024, 5, 15, 12);
      await txRepo.createTransaction(
        TransactionModel(
          id: id,
          type: type,
          amount: amount,
          description: id,
          categoryId: type == 'transfer' ? null : cat,
          paymentMethod: 'UPI',
          accountId: 'acc',
          destinationAccountId: type == 'transfer' ? 'acc2' : null,
          date: d,
          createdAt: d,
          updatedAt: d,
          splits: splits,
        ),
      );
    }

    Future<void> budget(
      String id,
      String cat,
      double limit, {
      String period = 'custom',
    }) => repo.createBudget(
      BudgetModel(
        id: id,
        categoryId: cat,
        period: period,
        amount: limit,
        startDate: winStart,
        endDate: winEnd,
        createdAt: DateTime(2024, 5, 1),
      ),
    );

    Future<double> spent(String id) async => (await repo.getActiveBudgets())
        .firstWhere((b) => b.id == id)
        .spentAmount;

    test(
      'window edges are inclusive, one millisecond outside is excluded',
      () async {
        await add('at_start', 10.10, date: winStart);
        await add('at_end', 20.20, date: winEnd);
        await add(
          'before',
          99,
          date: winStart.subtract(const Duration(milliseconds: 1)),
        );
        await add(
          'after',
          99,
          date: winEnd.add(const Duration(milliseconds: 1)),
        );
        await budget('b', 'food', 500);
        expect(await spent('b'), 30.30);
      },
    );

    test('income, transfers, soft-deleted and other-category expenses are not counted', () async {
      await add('e', 100);
      await add('income', 500, type: 'income');
      await add('transfer', 700, type: 'transfer');
      await add('other', 300, cat: 'fuel');
      await add('gone', 1000);
      await txRepo.softDeleteTransaction('gone');
      await budget('b', 'food', 500);
      await budget('f', 'fuel', 500);
      expect(await spent('b'), 100);
      expect(await spent('f'), 300);
    });

    test(
      'split lines count toward their own category, not the parent category',
      () async {
        await add(
          'split',
          300,
          splits: [
            TransactionSplitModel(
              id: 's1',
              transactionId: 'split',
              categoryId: 'food',
              amount: 100,
            ),
            TransactionSplitModel(
              id: 's2',
              transactionId: 'split',
              categoryId: 'fuel',
              amount: 200,
            ),
          ],
        );
        await budget('b', 'food', 500);
        await budget('f', 'fuel', 500);
        expect(await spent('b'), 100);
        expect(await spent('f'), 200);
      },
    );

    test('many small amounts sum without floating point drift', () async {
      for (var i = 0; i < 30; i++) {
        await add('t$i', 0.10);
      }
      await budget('b', 'food', 10);
      expect(await spent('b'), 3.0);
    });

    test(
      'a budget with no spending reports zero and keeps its limit',
      () async {
        await budget('b', 'food', 1234.56);
        final b = (await repo.getActiveBudgets()).single;
        expect(b.spentAmount, 0);
        expect(b.amount, 1234.56);
        expect(b.categoryName, 'Food');
        expect(b.remainingAmount, 1234.56);
      },
    );

    test(
      'monthly budget reports the current calendar month, not its stored range',
      () async {
        final now = DateTime.now();
        await add(
          'this_month',
          40,
          date: DateTime(now.year, now.month, 1, 0, 0, 0, 1),
        );
        await add(
          'last_month',
          99,
          date: DateTime(
            now.year,
            now.month,
            1,
          ).subtract(const Duration(days: 1)),
        );
        await budget('b', 'food', 100, period: 'monthly');
        final b = (await repo.getActiveBudgets()).single;
        expect(b.spentAmount, 40);
        expect(b.startDate, DateTime(now.year, now.month, 1));
      },
    );

    test('update and delete change only the targeted budget', () async {
      await budget('a', 'food', 100);
      await budget('b', 'fuel', 200);
      await repo.updateBudget(
        (await repo.getActiveBudgets())
            .firstWhere((x) => x.id == 'a')
            .copyWith(amount: 150),
      );
      await repo.deleteBudget('b');
      final left = await repo.getActiveBudgets();
      expect(left.map((x) => (x.id, x.amount)), [('a', 150.0)]);
    });
  });
}
