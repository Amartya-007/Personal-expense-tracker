import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/budget_model.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/budget_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';

import 'lane1_db_test_support.dart';

void main() {
  late Future<void> Function() close;
  final cats = CategoryRepository();

  setUpAll(() async => close = await openTestDatabase('lane1_cat'));
  tearDownAll(() => close());

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    for (final t in ['budgets', 'transactions', 'categories', 'accounts']) {
      await db.delete(t);
    }
    await AccountRepository().createAccount(testAccount('acc', 'Bank'));
    await cats.createCategory(testCategory('old', 'Old'));
    await cats.createCategory(testCategory('new', 'New'));
  });

  Future<void> addTx(String id, {DateTime? deletedAt}) async {
    final now = DateTime.now();
    await TransactionRepository().createTransaction(
      TransactionModel(
        id: id,
        type: 'expense',
        amount: 10,
        description: id,
        categoryId: 'old',
        paymentMethod: 'UPI',
        accountId: 'acc',
        date: now,
        createdAt: now,
        updatedAt: now,
      ),
    );
    if (deletedAt != null) {
      await TransactionRepository().softDeleteTransaction(id);
    }
  }

  test('unused category deletes without a replacement', () async {
    await cats.deleteCategory('old');
    expect((await cats.getAllCategories()).map((c) => c.id), ['new']);
  });

  test(
    'used category needs a replacement and nothing changes without one',
    () async {
      await addTx('t1');
      await expectLater(
        cats.deleteCategory('old'),
        throwsA(isA<CategoryInUseException>()),
      );
      expect((await cats.getAllCategories()).length, 2);
      final db = await DatabaseHelper.instance.database;
      expect(
        await db.query('transactions', where: "category_id = 'old'"),
        hasLength(1),
      );
    },
  );

  test(
    'active and soft-deleted transactions move to the replacement',
    () async {
      await addTx('live');
      await addTx('gone', deletedAt: DateTime.now());
      await cats.deleteCategory('old', replacementCategoryId: 'new');
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('transactions');
      expect(rows, hasLength(2));
      expect(rows.every((r) => r['category_id'] == 'new'), isTrue);
      expect((await cats.getAllCategories()).map((c) => c.id), ['new']);
    },
  );

  test(
    'a budget that would duplicate the replacement is merged, others move',
    () async {
      final now = DateTime.now();
      BudgetModel budget(String id, String cat, String period) => BudgetModel(
        id: id,
        categoryId: cat,
        period: period,
        amount: 100,
        startDate: now,
        endDate: now,
        createdAt: now,
      );
      final repo = BudgetRepository();
      await repo.createBudget(budget('b-old-month', 'old', 'monthly'));
      await repo.createBudget(budget('b-old-week', 'old', 'weekly'));
      await repo.createBudget(budget('b-new-month', 'new', 'monthly'));

      final merged = await cats.deleteCategory(
        'old',
        replacementCategoryId: 'new',
      );

      expect(merged, 1);
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'budgets',
        columns: ['id', 'category_id', 'amount'],
        orderBy: 'id',
      );
      expect(rows.map((r) => '${r['id']}:${r['category_id']}').toSet(), {
        'b-old-week:new',
        'b-new-month:new',
      });
      expect(
        rows.singleWhere((r) => r['id'] == 'b-new-month')['amount'],
        20000,
        reason: 'matching category budgets should add their paise limits',
      );
    },
  );
}
