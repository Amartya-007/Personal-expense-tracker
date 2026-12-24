import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:mykhata/core/theme/app_text.dart';
import 'package:mykhata/presentation/screens/tiffin/tiffin_meal_card.dart';
import 'package:mykhata/presentation/screens/tiffin/tiffin_settings_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/theme/app_theme.dart';
import 'package:mykhata/data/models/tiffin_models.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart';
import 'package:mykhata/data/repositories/recurring_payment_repository.dart';
import 'package:mykhata/domain/tiffin/ledger.dart';
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:mykhata/presentation/providers/tiffin_providers.dart';
import 'package:mykhata/presentation/providers/recurring_providers.dart';
import 'package:mykhata/presentation/screens/tiffin/tiffin_screen.dart';

class PreviewTiffin extends TiffinNotifier {
  PreviewTiffin() : super(TiffinRepository()) {
    state = AsyncValue.data(
      TiffinState(
        config: const TiffinConfig(
          provider: TiffinProviderRow(
            id: 'p',
            name: 'Homestyle Tiffin',
            createdAt: 0,
            updatedAt: 0,
          ),
          periods: [
            Period(
              id: 'p',
              start: '2026-11-01',
              end: '2026-11-30',
              allocation: 60,
              policy: CreditPolicy(CreditPolicyType.carryAll),
            ),
          ],
          versions: [],
          slotRows: [],
        ),
        month: '2026-11',
        selectedDate: '2026-11-22',
        days: {
          '2026-11-22': [
            for (final name in ['Breakfast', 'Lunch', 'Dinner'])
              DayMeal(
                slotKey: name.toLowerCase(),
                slotName: name,
                scheduledMinutes: name == 'Dinner' ? 1200 : 750,
                status: MealStatus.pending,
                persisted: false,
              ),
          ],
        },
        stats: const MonthStats(
          scheduled: 60,
          taken: 38,
          skipped: 4,
          pending: 18,
          percent: 63,
        ),
        summary: const PeriodSummary(
          allocation: 60,
          carriedIn: 0,
          consumed: 38,
          skipped: 4,
          pending: 18,
          expired: 0,
          adjustments: 0,
          available: 22,
        ),
      ),
    );
  }
  @override
  Future<void> reload() async {}
}

class PreviewPayments extends RecurringListNotifier {
  PreviewPayments() : super(RecurringPaymentRepository());
  @override
  Future<void> loadRecurringPayments() async {
    state = const AsyncValue.data([]);
  }
}

void main() {
  testWidgets('meal controls target only the selected custom meal', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (final name in ['Lunch', 'Dinner'])
                TiffinMealCard(
                  meal: DayMeal(
                    slotKey: name,
                    slotName: name,
                    scheduledMinutes: 750,
                    status: MealStatus.pending,
                    persisted: false,
                  ),
                  enabled: true,
                  onStatusChanged: (status) async {
                    calls.add('$name:${status.name}');
                  },
                ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('tiffin-meal-Dinner-taken')));
    await tester.pumpAndSettle();
    expect(calls, ['Dinner:taken']);
    await tester.tap(find.byKey(const ValueKey('tiffin-meal-Lunch-skipped')));
    await tester.pumpAndSettle();
    expect(calls, ['Dinner:taken', 'Lunch:skipped']);
  });
  testWidgets('populated tracker renders at phone width', (tester) async {
    const fontPath = String.fromEnvironment('PREVIEW_FONT');
    if (fontPath.isNotEmpty) {
      await tester.runAsync(() async {
        final bytes = await File(fontPath).readAsBytes();
        for (final family in {
          AppText.body(null).fontFamily!,
          AppText.title(null).fontFamily!,
          AppText.display(null).fontFamily!,
          AppText.caption(null).fontFamily!,
          AppText.bodyStrong(null).fontFamily!,
          AppText.overline(null).fontFamily!,
          AppText.button(null).fontFamily!,
          'Roboto',
        }) {
          await (FontLoader(
            family,
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        }
        const iconsPath = String.fromEnvironment('PREVIEW_ICONS');
        if (iconsPath.isNotEmpty) {
          final icons = await File(iconsPath).readAsBytes();
          await (FontLoader(
            'MaterialIcons',
          )..addFont(Future.value(ByteData.sublistView(icons)))).load();
        }
      });
    }
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tiffinProvider.overrideWith((ref) => PreviewTiffin()),
          recurringListProvider.overrideWith((ref) => PreviewPayments()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: RepaintBoundary(
            key: const ValueKey('capture'),
            child: const TiffinScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final layoutError = tester.takeException();
    const capture = String.fromEnvironment('CAPTURE');
    if (capture.isNotEmpty) {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('capture')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(capture).parent.create(recursive: true);
        await File(capture).writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    }
    expect(layoutError, isNull);
    for (final dark in [false, true]) {
      tester.view.physicalSize = const Size(320, 844);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tiffinProvider.overrideWith((ref) => PreviewTiffin()),
            recurringListProvider.overrideWith((ref) => PreviewPayments()),
          ],
          child: MaterialApp(
            theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const TiffinScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['This month in numbers']) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [tiffinProvider.overrideWith((ref) => PreviewTiffin())],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const TiffinSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
