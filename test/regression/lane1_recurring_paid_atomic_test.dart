import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/recurring_payment_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/recurring_payment_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lane1_db_test_support.dart';

void main() {
  late Future<void> Function() close;
  final repo = RecurringPaymentRepository();
  final due = DateTime(2024, 6, 1);

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    close = await openTestDatabase('lane1_recurring');
  });
  tearDownAll(() => close());

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    for (final t in ['transactions', 'recurring_payments', 'categories', 'accounts']) {
      await db.delete(t);
    }
    await AccountRepository().createAccount(testAccount('acc', 'Bank', balance: 1000));
    await CategoryRepository().createCategory(testCategory('cat', 'Rent'));
    await repo.createRecurringPayment(
      RecurringPaymentModel(
        id: 'rule',
        name: 'Rent',
        amount: 250.5,
        categoryId: 'cat',
        accountId: 'acc',
        paymentMethod: 'UPI',
        frequency: 'monthly',
        nextDueDate: due,
        createdAt: DateTime(2024),
      ),
    );
  });

  test('Paid records one expense, moves the due date and the balance once', () async {
    final rule = (await repo.getAllRecurringPayments()).single;
    await repo.processPaymentAction(rule, 'Paid');

    final db = await DatabaseHelper.instance.database;
    expect(await db.query('transactions'), hasLength(1));
    final after = (await repo.getAllRecurringPayments()).single;
    expect(after.nextDueDate, DateTime(2024, 7, 1));
    expect((await AccountRepository().getAccountById('acc'))!.currentBalance, 749.5);
  });

  test('a second tap on the same stale rule records nothing', () async {
    final stale = (await repo.getAllRecurringPayments()).single;
    await repo.processPaymentAction(stale, 'Paid');
    await repo.processPaymentAction(stale, 'Paid');

    final db = await DatabaseHelper.instance.database;
    expect(await db.query('transactions'), hasLength(1));
    expect((await AccountRepository().getAccountById('acc'))!.currentBalance, 749.5);
  });
}
