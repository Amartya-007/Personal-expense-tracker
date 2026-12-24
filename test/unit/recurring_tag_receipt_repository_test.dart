import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/core/utils/receipt_paths.dart';
import 'package:mykhata/data/models/receipt_model.dart';
import 'package:mykhata/data/models/recurring_payment_model.dart';
import 'package:mykhata/data/models/tag_model.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/receipt_repository.dart';
import 'package:mykhata/data/repositories/recurring_payment_repository.dart';
import 'package:mykhata/data/repositories/tag_repository.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../regression/lane1_db_test_support.dart';

void main() {
  late Future<void> Function() close;
  late Directory docs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    close = await openTestDatabase('rtr_repo');
    docs = await Directory.systemTemp.createTemp('mykhata_rtr_docs_');
    ReceiptPaths.debugDocumentsDir = docs.path;
  });
  tearDownAll(() async {
    ReceiptPaths.debugDocumentsDir = null;
    await close();
    try {
      await docs.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    for (final t in [
      'receipts',
      'transaction_tags',
      'tags',
      'transactions',
      'recurring_payments',
      'categories',
      'accounts',
    ]) {
      await db.delete(t);
    }
    await AccountRepository().createAccount(
      testAccount('acc', 'Bank', balance: 1000),
    );
    await CategoryRepository().createCategory(testCategory('cat', 'Rent'));
  });

  group('RecurringPaymentRepository.processPaymentAction', () {
    final repo = RecurringPaymentRepository();

    Future<RecurringPaymentModel> rule(
      String frequency,
      DateTime due, {
      double amount = 100,
    }) async {
      final r = RecurringPaymentModel(
        id: 'rule',
        name: 'Rent',
        amount: amount,
        categoryId: 'cat',
        accountId: 'acc',
        paymentMethod: 'UPI',
        frequency: frequency,
        nextDueDate: due,
        createdAt: DateTime(2024),
      );
      await repo.createRecurringPayment(r);
      return r;
    }

    Future<DateTime> nextDue() async =>
        (await repo.getAllRecurringPayments()).single.nextDueDate;

    test('Paid on Jan 31 monthly lands on the last day of February', () async {
      final r = await rule('monthly', DateTime(2025, 1, 31));
      await repo.processPaymentAction(r, 'Paid');
      expect(await nextDue(), DateTime(2025, 2, 28));
    });

    test('Paid on Jan 31 monthly in a leap year lands on Feb 29', () async {
      final r = await rule('monthly', DateTime(2024, 1, 31));
      await repo.processPaymentAction(r, 'Paid');
      expect(await nextDue(), DateTime(2024, 2, 29));
    });

    test('Paid in December rolls to January of the next year', () async {
      final r = await rule('monthly', DateTime(2024, 12, 15));
      await repo.processPaymentAction(r, 'Paid');
      expect(await nextDue(), DateTime(2025, 1, 15));
    });

    test(
      'Paid advances weekly, daily and yearly rules by one period',
      () async {
        for (final (freq, expected) in [
          ('weekly', DateTime(2024, 6, 8)),
          ('daily', DateTime(2024, 6, 2)),
          ('yearly', DateTime(2025, 6, 1)),
        ]) {
          final db = await DatabaseHelper.instance.database;
          await db.delete('recurring_payments');
          final r = await rule(freq, DateTime(2024, 6, 1));
          await repo.processPaymentAction(r, 'Paid');
          expect(await nextDue(), expected, reason: freq);
        }
      },
    );

    test('Paid creates a linked expense that lowers the account balance by exactly the amount', () async {
      final r = await rule('monthly', DateTime(2024, 6, 1), amount: 249.99);
      await repo.processPaymentAction(r, 'Paid');
      final db = await DatabaseHelper.instance.database;
      final tx = (await db.query('transactions')).single;
      expect(tx['type'], 'expense');
      expect(tx['recurring_payment_id'], 'rule');
      expect(tx['amount'], 24999);
      expect(
        (await AccountRepository().getAccountById('acc'))!.currentBalance,
        750.01,
      );
    });

    test('Later moves the due date by one day and records nothing', () async {
      final r = await rule('monthly', DateTime(2024, 6, 1));
      await repo.processPaymentAction(r, 'Later');
      expect(await nextDue(), DateTime(2024, 6, 2));
      final db = await DatabaseHelper.instance.database;
      expect(await db.query('transactions'), isEmpty);
      expect(
        (await AccountRepository().getAccountById('acc'))!.currentBalance,
        1000,
      );
    });

    test(
      "Don't remind skips to the next period without recording a payment",
      () async {
        final r = await rule('monthly', DateTime(2024, 6, 1));
        await repo.processPaymentAction(r, "Don't remind");
        expect(await nextDue(), DateTime(2024, 7, 1));
        final db = await DatabaseHelper.instance.database;
        expect(await db.query('transactions'), isEmpty);
      },
    );

    test(
      'Delete removes the rule but keeps payments already recorded',
      () async {
        final r = await rule('monthly', DateTime(2024, 6, 1));
        await repo.processPaymentAction(r, 'Paid');
        await repo.processPaymentAction(
          (await repo.getAllRecurringPayments()).single,
          'Delete',
        );
        final db = await DatabaseHelper.instance.database;
        expect(await repo.getAllRecurringPayments(), isEmpty);
        expect(await db.query('transactions'), hasLength(1));
      },
    );

    test(
      'list is ordered by next due date and carries category and account names',
      () async {
        await rule('monthly', DateTime(2024, 8, 1));
        await repo.createRecurringPayment(
          RecurringPaymentModel(
            id: 'sooner',
            name: 'Phone',
            amount: 10,
            categoryId: 'cat',
            accountId: 'acc',
            paymentMethod: 'UPI',
            frequency: 'monthly',
            nextDueDate: DateTime(2024, 7, 1),
            createdAt: DateTime(2024),
          ),
        );
        final all = await repo.getAllRecurringPayments();
        expect(all.map((e) => e.id), ['sooner', 'rule']);
        expect(all.first.categoryName, 'Rent');
        expect(all.first.accountName, 'Bank');
      },
    );
  });

  group('TagRepository', () {
    final repo = TagRepository();

    test('tag names are unique ignoring case; the duplicate is ignored, not an error', () async {
      await repo.createTag(TagModel(id: 't1', name: 'Travel'));
      await repo.createTag(TagModel(id: 't2', name: 'TRAVEL'));
      final all = await repo.getAllTags();
      expect(all.map((t) => t.id), ['t1']);
    });

    test('tags come back sorted by name', () async {
      await repo.createTag(TagModel(id: 'b', name: 'beta'));
      await repo.createTag(TagModel(id: 'a', name: 'alpha'));
      expect((await repo.getAllTags()).map((t) => t.name), ['alpha', 'beta']);
    });

    test(
      'deleting a tag removes it from transactions but keeps the transactions',
      () async {
        await repo.createTag(TagModel(id: 't1', name: 'Trip'));
        final now = DateTime(2024, 6, 1);
        await TransactionRepository().createTransaction(
          TransactionModel(
            id: 'tx',
            type: 'expense',
            amount: 50,
            description: 'Taxi',
            categoryId: 'cat',
            paymentMethod: 'UPI',
            accountId: 'acc',
            date: now,
            createdAt: now,
            updatedAt: now,
            tags: [TagModel(id: 't1', name: 'Trip')],
          ),
        );
        expect(
          (await TransactionRepository().getTransactionById('tx'))!.tags
              .map((t) => t.name),
          ['Trip'],
        );

        await repo.deleteTag('t1');

        final tx = await TransactionRepository().getTransactionById('tx');
        expect(tx, isNotNull);
        expect(tx!.tags, isEmpty);
        expect(
          (await AccountRepository().getAccountById('acc'))!.currentBalance,
          950,
        );
      },
    );
  });

  group('ReceiptRepository and receipt files', () {
    Future<(File, File)> files(String name) async {
      final img = File(p.join(docs.path, 'receipts', '$name.jpg'));
      final thumb = File(
        p.join(docs.path, 'receipts', 'thumbnails', 'thumb_$name.jpg'),
      );
      await img.create(recursive: true);
      await thumb.create(recursive: true);
      return (img, thumb);
    }

    Future<void> txWithReceipt(String name) async {
      final now = DateTime(2024, 6, 1);
      await TransactionRepository().createTransaction(
        TransactionModel(
          id: 'tx_$name',
          type: 'expense',
          amount: 80,
          description: 'Dinner',
          categoryId: 'cat',
          paymentMethod: 'UPI',
          accountId: 'acc',
          date: now,
          createdAt: now,
          updatedAt: now,
          receipts: [
            ReceiptModel(
              id: 'r_$name',
              transactionId: 'tx_$name',
              filePath: 'receipts/$name.jpg',
              thumbnailPath: 'receipts/thumbnails/thumb_$name.jpg',
              createdAt: now,
            ),
          ],
        ),
      );
    }

    test('deleteReceipt removes the row and both files, and leaves other receipts alone', () async {
      final (img, thumb) = await files('a');
      final (otherImg, _) = await files('b');
      await txWithReceipt('a');
      await txWithReceipt('b');
      final repo = ReceiptRepository();
      final target = (await repo.getAllReceipts()).firstWhere(
        (r) => r.id == 'r_a',
      );

      await repo.deleteReceipt(target);

      expect((await repo.getAllReceipts()).map((r) => r.id), ['r_b']);
      expect(await img.exists(), isFalse);
      expect(await thumb.exists(), isFalse);
      expect(await otherImg.exists(), isTrue);
    });

    test(
      'deleteReceipt still removes the row when the files are already gone',
      () async {
        await txWithReceipt('c');
        final repo = ReceiptRepository();
        await repo.deleteReceipt((await repo.getAllReceipts()).single);
        expect(await repo.getAllReceipts(), isEmpty);
      },
    );

    test(
      'permanently deleting a transaction removes its receipt rows and files',
      () async {
        final (img, thumb) = await files('d');
        await txWithReceipt('d');
        await TransactionRepository().permanentlyDeleteTransaction('tx_d');
        expect(await ReceiptRepository().getAllReceipts(), isEmpty);
        expect(await img.exists(), isFalse);
        expect(await thumb.exists(), isFalse);
        expect(
          (await AccountRepository().getAccountById('acc'))!.currentBalance,
          1000,
        );
      },
    );

    test(
      'soft delete keeps receipt files so Undo can bring them back',
      () async {
        final (img, _) = await files('e');
        await txWithReceipt('e');
        final txRepo = TransactionRepository();
        await txRepo.softDeleteTransaction('tx_e');
        expect(await img.exists(), isTrue);
        await txRepo.restoreTransaction('tx_e');
        expect(
          (await txRepo.getTransactionById('tx_e'))!.receipts,
          hasLength(1),
        );
      },
    );
  });
}
