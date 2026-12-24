import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:mykhata/presentation/screens/tiffin/day_detail_sheet.dart';

const _today = '2025-06-10';

DayMeal _meal(MealStatus s) => DayMeal(
  slotKey: 'lunch',
  slotName: 'Lunch',
  scheduledMinutes: 750,
  status: s,
  persisted: true,
);

Finder _action(MealStatus s) =>
    find.byKey(ValueKey('tiffin-action-lunch-${s.name}'));

void main() {
  final calls = <(MealStatus, bool)>[];

  Future<void> pump(
    WidgetTester tester, {
    MealStatus status = MealStatus.pending,
    String date = _today,
    bool hasPeriod = true,
  }) async {
    calls.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DayDetailContent(
            date: date,
            today: _today,
            hasPeriod: hasPeriod,
            meals: [_meal(status)],
            actualMinutes: status == MealStatus.taken ? {'lunch': 750} : {},
            onStatus:
                (meal, s, {actualMinutes, clearRememberedTime = false}) async {
                  calls.add((s, clearRememberedTime));
                },
            onActualTime: (meal, minutes) async {},
          ),
        ),
      ),
    );
  }

  for (final s in [
    MealStatus.taken,
    MealStatus.skipped,
    MealStatus.cancelled,
  ]) {
    testWidgets('${s.name} from pending calls back without a dialog', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(_action(s));
      await tester.pumpAndSettle();
      expect(calls, [(s, false)]);
      expect(find.byType(AlertDialog), findsNothing);
    });
  }

  testWidgets('leaving Taken asks to clear the time; Clear time passes true', (
    tester,
  ) async {
    await pump(tester, status: MealStatus.taken);
    await tester.tap(_action(MealStatus.skipped));
    await tester.pumpAndSettle();
    expect(find.text('Clear the recorded time?'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('tiffin-clear-time-clear')));
    await tester.pumpAndSettle();
    expect(calls, [(MealStatus.skipped, true)]);
  });

  testWidgets('Keep time passes false', (tester) async {
    await pump(tester, status: MealStatus.taken);
    await tester.tap(_action(MealStatus.cancelled));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tiffin-clear-time-keep')));
    await tester.pumpAndSettle();
    expect(calls, [(MealStatus.cancelled, false)]);
  });

  testWidgets('Cancel makes no change', (tester) async {
    await pump(tester, status: MealStatus.taken);
    await tester.tap(_action(MealStatus.skipped));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tiffin-clear-time-cancel')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  });

  testWidgets('future Taken is rejected with a message', (tester) async {
    await pump(tester, date: '2025-06-11');
    await tester.tap(_action(MealStatus.taken));
    await tester.pumpAndSettle();
    expect(find.text('Future meals cannot be marked Taken.'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('actions are disabled without a period', (tester) async {
    await pump(tester, hasPeriod: false);
    expect(find.byKey(const ValueKey('tiffin-no-period')), findsOneWidget);
    for (final s in MealStatus.values) {
      expect(tester.widget<ChoiceChip>(_action(s)).onSelected, isNull);
    }
  });
}
