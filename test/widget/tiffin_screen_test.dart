import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/theme/app_theme.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart';
import 'package:mykhata/domain/tiffin/bulk_skip_planner.dart';
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/presentation/providers/tiffin_providers.dart';
import 'package:mykhata/presentation/screens/settings/settings_screen.dart';
import 'package:mykhata/presentation/screens/tiffin/bulk_skip_sheet.dart';
import 'package:mykhata/presentation/screens/tiffin/tiffin_history_screen.dart';
import 'package:mykhata/presentation/screens/tiffin/tiffin_screen.dart';
import 'package:mykhata/presentation/screens/tiffin/tiffin_settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Empty (no provider) Tiffin state; the notifier never touches the database.
class _EmptyTiffin extends TiffinNotifier {
  _EmptyTiffin() : super(TiffinRepository()) {
    state = const AsyncValue.data(
      TiffinState(
        config: null,
        month: '2025-03',
        selectedDate: '2025-03-05',
        days: {},
        stats: MonthStats(
          scheduled: 0,
          taken: 0,
          skipped: 0,
          pending: 0,
          percent: 0,
        ),
        summary: null,
      ),
    );
  }

  @override
  Future<void> reload() async {}
}

/// History with no entries and no bulk operations.
class _EmptyHistory extends TiffinHistoryNotifier {
  _EmptyHistory() : super(TiffinRepository(), () async {}) {
    state = const AsyncValue.data(HistoryState(hasMore: false));
  }

  @override
  Future<void> reload() async {}
}

final _overrides = [
  tiffinProvider.overrideWith((ref) => _EmptyTiffin()),
  tiffinHistoryProvider.overrideWith((ref) => _EmptyHistory()),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> tallSurface(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    await tallSurface(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides,
        child: MaterialApp(theme: AppTheme.lightTheme, home: home),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('empty state shows one action that opens settings', (
    tester,
  ) async {
    await pumpApp(tester, const TiffinScreen());

    final action = find.byKey(const ValueKey('tiffin-empty-settings'));
    expect(action, findsOneWidget);

    await tester.ensureVisible(action);
    await tester.tap(find.text('Set up tiffin'));
    await tester.pump(); // starts the route
    await tester.pump(const Duration(seconds: 1)); // finishes the transition
    expect(find.byType(TiffinSettingsScreen), findsOneWidget);
  });

  testWidgets('Settings "Tiffin tracker" row opens the Tiffin screen', (
    tester,
  ) async {
    await pumpApp(tester, const SettingsScreen());

    final row = find.text('Tiffin tracker');
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await tester.pump(); // starts the route
    await tester.pump(const Duration(seconds: 1)); // finishes the transition
    expect(find.byType(TiffinScreen), findsOneWidget);
  });

  testWidgets('history empty state offers clear filters', (tester) async {
    await pumpApp(tester, const TiffinHistoryScreen());

    expect(
      find.byKey(const ValueKey('tiffin-history-clear-filters')),
      findsOneWidget,
    );
  });

  testWidgets('bulk skip confirm is disabled when no meals match', (
    tester,
  ) async {
    await tallSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: BulkSkipContent(
            slots: const [],
            initialStart: '2025-03-03',
            initialEnd: '2025-03-03',
            onPreview: (start, end, scope) async => const BulkPlan(
              changes: [],
              takenToOverwrite: [],
              alreadySkipped: 0,
              datesOutsidePeriods: [],
            ),
            onConfirm: ({
              required plan,
              required overwriteTaken,
              required start,
              required end,
              required scope,
              reason,
            }) async {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('0 meals will be skipped'), findsOneWidget);
    final confirm = tester.widget<FilledButton>(
      find.byKey(const ValueKey('tiffin-bulk-confirm')),
    );
    expect(confirm.onPressed, isNull);
  });
}
