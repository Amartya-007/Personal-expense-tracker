import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/theme/app_palette.dart';
import 'package:mykhata/core/theme/app_theme.dart';
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:mykhata/presentation/screens/tiffin/tiffin_calendar.dart';

// March 2025: the 1st is a Saturday, the 3rd a Monday.
const _month = '2025-03';
const _weekend = '2025-03-01';
const _weekday = '2025-03-03';
const _today = '2025-03-05';
const _selected = '2025-03-10';

DayMeal _meal(String key, int minutes, MealStatus s) => DayMeal(
  slotKey: key,
  slotName: key,
  scheduledMinutes: minutes,
  status: s,
  persisted: true,
);

Finder _cell(String date) => find.byKey(ValueKey('tiffin-day-$date'));

Finder _icon(String date, IconData icon) =>
    find.descendant(of: _cell(date), matching: find.byIcon(icon));

BoxDecoration _decoration(WidgetTester tester, String date) {
  final box = tester.widget<Container>(
    find.descendant(of: _cell(date), matching: find.byType(Container)).first,
  );
  return box.decoration! as BoxDecoration;
}

void main() {
  final days = <String, List<DayMeal>>{
    _weekday: [
      _meal('lunch', 720, MealStatus.taken),
      _meal('dinner', 1200, MealStatus.skipped),
    ],
    _weekend: [_meal('lunch', 720, MealStatus.pending)],
    '2025-03-04': [
      _meal('lunch', 720, MealStatus.cancelled),
      _meal('dinner', 1200, MealStatus.pending),
    ],
  };

  Future<List<String>> pump(
    WidgetTester tester, {
    ThemeData? theme,
    List<String>? taps,
  }) async {
    final tapped = taps ?? <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: TiffinCalendar(
              month: _month,
              today: _today,
              selectedDate: _selected,
              days: days,
              onDateSelected: tapped.add,
              onMonthChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    return tapped;
  }

  testWidgets('two indicators on a weekday, one on a weekend', (tester) async {
    await pump(tester);
    expect(
      find.descendant(of: _cell(_weekday), matching: find.byType(Icon)),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: _cell(_weekend), matching: find.byType(Icon)),
      findsOneWidget,
    );
  });

  testWidgets('today and selected date are highlighted differently', (
    tester,
  ) async {
    await pump(tester);
    final p = AppPalette.light;
    final today = _decoration(tester, _today);
    final selected = _decoration(tester, _selected);
    final plain = _decoration(tester, _weekday);

    expect(today.color, p.primarySoft);
    expect(today.border, isNull);
    expect(selected.color, isNull);
    expect((selected.border! as Border).top.color, p.primary);
    expect(plain.color, isNull);
    expect(plain.border, isNull);
  });

  for (final (name, theme) in [
    ('light', AppTheme.lightTheme),
    ('dark', AppTheme.darkTheme),
  ]) {
    testWidgets('indicator shape differs per status ($name theme)', (
      tester,
    ) async {
      await pump(tester, theme: theme);
      expect(_icon(_weekday, Icons.check_circle_rounded), findsOneWidget);
      expect(_icon(_weekday, Icons.skip_next_rounded), findsOneWidget);
      expect(_icon('2025-03-04', Icons.block_rounded), findsOneWidget);
      expect(
        _icon('2025-03-04', Icons.radio_button_unchecked_rounded),
        findsOneWidget,
      );
    });
  }

  testWidgets('tapping a day selects that date', (tester) async {
    final taps = await pump(tester);
    await tester.tap(_cell(_weekday));
    expect(taps, [_weekday]);
  });
}
