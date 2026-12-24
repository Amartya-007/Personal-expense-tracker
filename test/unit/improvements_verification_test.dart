import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/core/theme/app_theme.dart';
import 'package:mykhata/core/utils/receipt_paths.dart';
import 'package:mykhata/data/models/account_model.dart';
import 'package:mykhata/data/models/analytics_summary_model.dart';
import 'package:mykhata/data/models/category_model.dart';
import 'package:mykhata/data/models/expense_split_model.dart';
import 'package:mykhata/data/models/khata_entry_model.dart';
import 'package:mykhata/data/models/receipt_model.dart';
import 'package:mykhata/data/models/split_participant_model.dart';
import 'package:mykhata/data/models/tag_model.dart';
import 'package:mykhata/data/models/transaction_model.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/data/repositories/expense_group_repository.dart';
import 'package:mykhata/data/repositories/expense_split_repository.dart';
import 'package:mykhata/data/repositories/khata_repository.dart';
import 'package:mykhata/data/repositories/tag_repository.dart';
import 'package:mykhata/data/repositories/transaction_repository.dart';
import 'package:mykhata/presentation/providers/auth_provider.dart';
import 'package:mykhata/presentation/providers/category_providers.dart';
import 'package:mykhata/presentation/providers/insights_providers.dart';
import 'package:mykhata/presentation/providers/settings_providers.dart';
import 'package:mykhata/presentation/providers/tag_providers.dart';
import 'package:mykhata/presentation/providers/transaction_providers.dart';
import 'package:mykhata/presentation/screens/insights/insights_screen.dart';
import 'package:mykhata/presentation/screens/settings/categories_management_screen.dart';
import 'package:mykhata/presentation/screens/settings/settings_screen.dart';
import 'package:mykhata/presentation/screens/settings/tags_management_screen.dart';
import 'package:mykhata/presentation/widgets/receipt_viewer.dart';
import 'package:mykhata/presentation/widgets/section_header.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('mykhata_improvements_');
    ReceiptPaths.debugDocumentsDir = tempDir.path;
  });

  setUp(() async {
    await DatabaseHelper.instance.close();
    final path = p.join(
      tempDir.path,
      'db_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    DatabaseHelper.setCustomDatabasePath(path);
  });

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    ReceiptPaths.debugDocumentsDir = null;
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('Category edit and safe delete', () {
    test('updates name, icon, and color while preserving ID', () async {
      final repo = CategoryRepository();
      final created = CategoryModel(
        id: 'cat_custom_1',
        name: 'Coffee',
        icon: 'local_cafe',
        color: 0xFFF97316,
        type: 'expense',
        createdAt: DateTime(2025, 1, 1),
      );
      await repo.createCategory(created);

      final updated = created.copyWith(
        name: 'Tea & Coffee',
        icon: 'restaurant',
        color: 0xFF0D9488,
      );
      await repo.updateCategory(updated);

      final all = await repo.getAllCategories();
      final match = all.firstWhere((c) => c.id == 'cat_custom_1');
      expect(match.name, 'Tea & Coffee');
      expect(match.icon, 'restaurant');
      expect(match.color, 0xFF0D9488);
    });

    test('deleting category moves category_rules to replacement', () async {
      final repo = CategoryRepository();
      final db = await DatabaseHelper.instance.database;
      await repo.createCategory(
        CategoryModel(
          id: 'cat_old',
          name: 'Old Cat',
          icon: 'category',
          color: 0xFF64748B,
          type: 'expense',
          createdAt: DateTime(2025, 1, 1),
        ),
      );
      await repo.createCategory(
        CategoryModel(
          id: 'cat_new',
          name: 'New Cat',
          icon: 'category',
          color: 0xFF0D9488,
          type: 'expense',
          createdAt: DateTime(2025, 1, 1),
        ),
      );
      await AccountRepository().createAccount(
        AccountModel(
          id: 'acc_1',
          name: 'Wallet',
          currentBalance: 500,
          initialBalance: 500,
          createdAt: DateTime(2025, 1, 1),
          updatedAt: DateTime(2025, 1, 1),
        ),
      );
      await TransactionRepository().createTransaction(
        TransactionModel(
          id: 'tx_1',
          type: 'expense',
          amount: 50,
          description: 'Matcha',
          categoryId: 'cat_old',
          paymentMethod: 'Cash',
          accountId: 'acc_1',
          date: DateTime(2025, 1, 2),
          createdAt: DateTime(2025, 1, 2),
          updatedAt: DateTime(2025, 1, 2),
        ),
      );
      await db.insert('category_rules', {
        'id': 'rule_custom_matcha',
        'keyword': 'matcha_custom_test',
        'category_id': 'cat_old',
        'created_at': DateTime(2025, 1, 1).millisecondsSinceEpoch,
      });

      await repo.deleteCategory('cat_old', replacementCategoryId: 'cat_new');

      final rules = await db.query(
        'category_rules',
        where: 'id = ?',
        whereArgs: ['rule_custom_matcha'],
      );
      expect(rules, hasLength(1));
      expect(rules.first['category_id'], 'cat_new');
    });
  });

  group('Tag rename, duplicate check, and usage count', () {
    test('renames tag preserving ID and transaction links', () async {
      final tagRepo = TagRepository();
      final now = DateTime(2025, 1, 1);
      await AccountRepository().createAccount(
        AccountModel(
          id: 'acc_t',
          name: 'Bank',
          currentBalance: 1000,
          initialBalance: 1000,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await tagRepo.createTag(TagModel(id: 'tag_1', name: 'Goa'));
      await tagRepo.createTag(TagModel(id: 'tag_2', name: 'Work'));

      await TransactionRepository().createTransaction(
        TransactionModel(
          id: 'tx_tag_1',
          type: 'expense',
          amount: 120,
          description: 'Ferry',
          categoryId: 'cat_food',
          paymentMethod: 'UPI',
          accountId: 'acc_t',
          date: now,
          createdAt: now,
          updatedAt: now,
          tags: [TagModel(id: 'tag_1', name: 'Goa')],
        ),
      );

      expect(await tagRepo.getUsageCount('tag_1'), 1);
      expect(await tagRepo.getUsageCount('tag_2'), 0);

      // Duplicate rename (case-insensitive) is rejected.
      await expectLater(
        tagRepo.updateTag(TagModel(id: 'tag_1', name: 'work')),
        throwsA(isA<DuplicateTagException>()),
      );

      await tagRepo.updateTag(TagModel(id: 'tag_1', name: 'Goa Trip'));

      final tx = await TransactionRepository().getTransactionById('tx_tag_1');
      expect(tx!.tags.map((t) => '${t.id}:${t.name}'), ['tag_1:Goa Trip']);
    });
  });

  group('Khata and Group member removal integrity', () {
    test('archived members are excluded from group member counts', () async {
      final khataRepo = KhataRepository();
      final groupRepo = ExpenseGroupRepository();

      final p1 = await khataRepo.createPerson(name: 'Riya');
      final p2 = await khataRepo.createPerson(name: 'Kabir');

      final group = await groupRepo.createGroup(
        name: 'Flatmates',
        memberPersonIds: [p1.id, p2.id],
      );
      expect(group.memberCount, 2);

      await khataRepo.addEntry(
        personId: p2.id,
        type: KhataEntryType.lent,
        amount: 250,
        date: DateTime(2025, 1, 5),
      );

      final splitRepo = ExpenseSplitRepository();
      await splitRepo.createSplit(
        split: ExpenseSplitModel(
          id: 'sp_1',
          groupId: group.id,
          title: 'Electricity',
          totalAmount: 500,
          payerType: 'user',
          splitMode: SplitMode.equal,
          date: DateTime(2025, 1, 6),
          createdAt: DateTime(2025, 1, 6),
          updatedAt: DateTime(2025, 1, 6),
        ),
        participants: [
          SplitParticipantModel(
            id: 'sp_p1',
            splitId: 'sp_1',
            isUser: true,
            isPayer: true,
            personName: 'You',
            shareValue: 1,
            allocatedAmount: 250,
            createdAt: DateTime(2025, 1, 6),
            updatedAt: DateTime(2025, 1, 6),
          ),
          SplitParticipantModel(
            id: 'sp_p2',
            splitId: 'sp_1',
            personId: p2.id,
            personName: p2.name,
            shareValue: 1,
            allocatedAmount: 250,
            createdAt: DateTime(2025, 1, 6),
            updatedAt: DateTime(2025, 1, 6),
          ),
        ],
      );

      final usage = await khataRepo.getPersonUsage(p2.id);
      expect(usage.entries, greaterThanOrEqualTo(1));
      expect(usage.splits, 1);
      expect(usage.groups, 1);
      expect(usage.hasHistory, isTrue);

      expect(await groupRepo.getMemberSplitCount(group.id, p2.id), 1);

      // Archiving hides Kabir from group list member_count and detail members
      // while preserving ledger and split history.
      await khataRepo.setArchived(p2.id, true);
      final groups = await groupRepo.getGroups();
      expect(groups.firstWhere((g) => g.id == group.id).memberCount, 1);
      final members = await groupRepo.getGroupMembers(group.id);
      expect(members.map((m) => m.id), [p1.id]);

      final archivedKabir = await khataRepo.getPersonById(p2.id);
      expect(archivedKabir!.netBalance, 250);
    });
  });

  group('Startup synchronous SharedPreferences injection', () {
    test('providers initialize synchronously without loading splash', () async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefThemeMode: 'dark',
        AppConstants.prefUserName: 'Priya',
        AppConstants.prefBiometricsEnabled: false,
        AppConstants.prefPrivacyMode: true,
        AppConstants.prefHapticsEnabled: false,
        AppConstants.prefReminderLeadDays: 2,
      });
      final prefs = await SharedPreferences.getInstance();

      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(container.read(themeModeProvider), ThemeMode.dark);
      expect(container.read(userNameProvider), 'Priya');
      expect(container.read(privacyModeProvider), isTrue);
      expect(container.read(hapticsEnabledProvider), isFalse);
      expect(container.read(reminderLeadDaysProvider), 2);

      final auth = container.read(authProvider);
      expect(auth.isReady, isTrue);
      expect(auth.isUnlocked, isTrue);
      expect(auth.isBiometricsEnabled, isFalse);
    });

    test('measures timezone DB init vs warm DB open', () async {
      final dbWatch = Stopwatch()..start();
      await DatabaseHelper.instance.database;
      dbWatch.stop();

      final tzWatch = Stopwatch()..start();
      tz_data.initializeTimeZones();
      tzWatch.stop();

      // Sanity assertions (timings printed in test output for reporting).
      expect(dbWatch.elapsedMilliseconds, greaterThanOrEqualTo(0));
      expect(tzWatch.elapsedMilliseconds, greaterThanOrEqualTo(0));
      // ignore: avoid_print
      print(
        'BENCHMARK: db_open=${dbWatch.elapsedMilliseconds}ms, '
        'tz_init=${tzWatch.elapsedMilliseconds}ms',
      );
    });
  });

  group('UI widgets and overflow checks', () {
    Widget wrap({
      required Widget child,
      List<Override> overrides = const [],
      double width = 320,
      double textScale = 1.4,
    }) {
      return ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 760),
              textScaler: TextScaler.linear(textScale),
            ),
            child: child,
          ),
        ),
      );
    }

    testWidgets('SectionHeader handles long titles at narrow width and scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        wrap(
          child: Scaffold(
            body: SectionHeader(
              title: 'Very Long Financial Section Heading Title',
              actionLabel: 'See all',
              onAction: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('ReceiptViewer shows Linked expense section and missing state', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final receipt = ReceiptModel(
        id: 'rc_1',
        transactionId: 'missing_tx',
        filePath: 'receipts/missing.jpg',
        thumbnailPath: 'receipts/thumbnails/thumb_missing.jpg',
        createdAt: DateTime(2025, 1, 10, 14, 30),
      );

      await tester.pumpWidget(
        wrap(
          width: 360,
          textScale: 1.2,
          overrides: [
            transactionDetailProvider('missing_tx')
                .overrideWith((ref) async => null),
          ],
          child: ReceiptViewer(receipt: receipt),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('LINKED EXPENSE'), findsOneWidget);
      expect(
        find.textContaining('No linked expense found'),
        findsOneWidget,
      );
    });

    testWidgets('ReceiptViewer displays linked transaction details', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime(2025, 2, 14, 19, 15);
      final receipt = ReceiptModel(
        id: 'rc_2',
        transactionId: 'tx_link',
        filePath: 'receipts/missing2.jpg',
        thumbnailPath: 'receipts/thumbnails/thumb_missing2.jpg',
        createdAt: now,
      );
      final tx = TransactionModel(
        id: 'tx_link',
        type: 'expense',
        amount: 123456.78,
        description: 'Anniversary Dinner at Seaside Bistro',
        categoryName: 'Food & Dining',
        accountName: 'HDFC Savings',
        paymentMethod: 'Credit Card',
        accountId: 'acc_1',
        date: now,
        createdAt: now,
        updatedAt: now,
        note: 'Table near window',
      );

      await tester.pumpWidget(
        wrap(
          width: 360,
          textScale: 1.3,
          overrides: [
            transactionDetailProvider('tx_link')
                .overrideWith((ref) async => tx),
          ],
          child: ReceiptViewer(receipt: receipt),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('LINKED EXPENSE'), findsOneWidget);
      expect(find.text('Anniversary Dinner at Seaside Bistro'), findsOneWidget);
      expect(find.text('HDFC Savings'), findsOneWidget);
      expect(find.text('View transaction'), findsOneWidget);
    });

    testWidgets(
      'CategoriesManagementScreen allows editing default and deleting custom',
      (tester) async {
        final cats = [
          CategoryModel(
            id: 'cat_food',
            name: 'Food & Dining',
            icon: 'restaurant',
            color: 0xFFEF4444,
            type: 'expense',
            isDefault: true,
            createdAt: DateTime(2025, 1, 1),
          ),
          CategoryModel(
            id: 'cat_custom_ui',
            name: 'Coffee',
            icon: 'local_cafe',
            color: 0xFFF97316,
            type: 'expense',
            createdAt: DateTime(2025, 1, 1),
          ),
        ];

        await tester.pumpWidget(
          wrap(
            width: 360,
            textScale: 1.2,
            overrides: [
              categoriesListProvider.overrideWith((ref) async => cats),
            ],
            child: const CategoriesManagementScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Edit category'), findsNWidgets(2));
        expect(find.byTooltip('Delete category'), findsOneWidget);
      },
    );

    testWidgets('TagsManagementScreen shows rename and delete actions', (
      tester,
    ) async {
      final tags = [
        TagModel(id: 't1', name: 'College'),
        TagModel(id: 't2', name: 'Long Trip Name Here'),
      ];

      await tester.pumpWidget(
        wrap(
          width: 360,
          textScale: 1.2,
          overrides: [
            tagsListProvider.overrideWith((ref) async => tags),
          ],
          child: const TagsManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Rename tag'), findsNWidgets(2));
      expect(find.byTooltip('Delete tag'), findsNWidgets(2));
    });

    testWidgets('SettingsScreen renders cleanly on narrow width & large font', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        AppConstants.prefUserName: 'Aarav Sharma',
        AppConstants.prefThemeMode: 'light',
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        wrap(
          width: 320,
          textScale: 1.4,
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const SettingsScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(tester.takeException(), isNull);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('MANAGE'), findsOneWidget);
    });

    testWidgets(
      'InsightsScreen wraps "Spending exceeds income" without truncation',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final summary = AnalyticsSummaryModel(
          totalIncome: 10000,
          totalExpense: 18500.50,
          netSavings: -8500.50,
          categoryBreakdown: const [],
          paymentMethodBreakdown: [
            PaymentMethodSpending(
              paymentMethod: 'Credit Card',
              totalAmount: 12000.50,
            ),
            PaymentMethodSpending(
              paymentMethod: 'UPI',
              totalAmount: 6500,
            ),
          ],
          accountBreakdown: const [],
        );

        await tester.pumpWidget(
          wrap(
            width: 320,
            textScale: 1.4,
            overrides: [
              analyticsSummaryProvider.overrideWith((ref) async => summary),
              spendingTrendProvider.overrideWith((ref) async => const []),
            ],
            child: const InsightsScreen(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(tester.takeException(), isNull);
        final labelFinder = find.text('Spending exceeds income');
        expect(labelFinder, findsOneWidget);
        final labelText = tester.widget<Text>(labelFinder);
        expect(labelText.maxLines, isNull);
        expect(labelText.overflow, isNot(TextOverflow.ellipsis));

        final detailFinder = find.textContaining('Expenses exceeded income by');
        expect(detailFinder, findsOneWidget);
        final detailText = tester.widget<Text>(detailFinder);
        expect(detailText.maxLines, isNull);
        expect(detailText.overflow, isNot(TextOverflow.ellipsis));
      },
    );
  });
}
