import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../regression/lane1_db_test_support.dart';

/// Writes that must be refused leave no row and no balance change behind.
void main() {
  late Future<void> Function() close;
  final repo = TransactionRepository();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    close = await openTestDatabase('tx_write_validation');
  });
  tearDownAll(() => close());

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    for (final t in ['transactions', 'categories', 'accounts']) {
      await db.delete(t);
    }
    await AccountRepository().createAccount(testAccount('a', 'Bank', balance: 1000));
    await AccountRepository().createAccount(testAccount('b', 'Wallet', balance: 0));
    await CategoryRepository().createCategory(testCategory('food', 'Food'));
  });

  TransactionModel tx({
    String id = 'x',
    String type = 'expense',
    double amount = 100,
    String? destination,
  }) {
    final d = DateTime(2024, 6, 1, 12);
    return TransactionModel(
      id: id,
      type: type,
      amount: amount,
      description: 'Lunch',
      categoryId: type == 'transfer' ? null : 'food',
      paymentMethod: 'UPI',
      accountId: 'a',
      destinationAccountId: destination,
      date: d,
      createdAt: d,
      updatedAt: d,
    );
  }

  Future<String> state() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('transactions', orderBy: 'id');
    final a = (await AccountRepository().getAccountById('a'))!.currentBalance;
    final b = (await AccountRepository().getAccountById('b'))!.currentBalance;
    return '${rows.map((r) => '${r['id']}:${r['type']}:${r['amount']}').join(',')} | $a | $b';
  }

  test('a transfer without a destination is refused and nothing is written', () async {
    await expectLater(repo.createTransaction(tx(type: 'transfer')), throwsArgumentError);
    expect(await state(), ' | 1000.0 | 0.0');
  });

  test('a transfer to the same account is refused and nothing is written', () async {
    await expectLater(repo.createTransaction(tx(type: 'transfer', destination: 'a')), throwsArgumentError);
    expect(await state(), ' | 1000.0 | 0.0');
  });

  test('a valid transfer moves money between the two accounts only', () async {
    await repo.createTransaction(tx(type: 'transfer', amount: 250.5, destination: 'b'));
    expect(await state(), 'x:transfer:25050 | 749.5 | 250.5');
  });

  test('NaN and infinite amounts never reach the database', () async {
    await expectLater(repo.createTransaction(tx(amount: double.nan)), throwsArgumentError);
    await expectLater(repo.createTransaction(tx(amount: double.infinity)), throwsArgumentError);
    expect(await state(), ' | 1000.0 | 0.0');
  });

  test('editing an expense into an invalid transfer rolls back the whole edit', () async {
    await repo.createTransaction(tx(amount: 100));
    final before = await state();
    expect(before, 'x:expense:10000 | 900.0 | 0.0');

    await expectLater(repo.updateTransaction(tx(type: 'transfer', amount: 300, destination: 'a')), throwsArgumentError);

    expect(await state(), before);
  });

  test('editing an amount reverses the old effect and applies the new one once', () async {
    await repo.createTransaction(tx(amount: 100));
    await repo.updateTransaction(tx(amount: 40.4));
    expect(await state(), 'x:expense:4040 | 959.6 | 0.0');
  });

  test('a duplicate id is refused without moving the balance a second time', () async {
    await repo.createTransaction(tx(amount: 100));
    await expectLater(repo.createTransaction(tx(amount: 100)), throwsA(anything));
    expect(await state(), 'x:expense:10000 | 900.0 | 0.0');
  });
}
