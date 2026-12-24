import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import 'tiffin_design.dart';

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const _weekdayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

/// Full month grid. Selected day is a filled circle-cornered tile, today is a
/// soft tint, and every meal gets a status glyph with its own shape.
class TiffinCalendar extends StatelessWidget {
  const TiffinCalendar({
    super.key,
    required this.month,
    required this.today,
    required this.selectedDate,
    required this.days,
    required this.onDateSelected,
    required this.onMonthChanged,
  });

  final String month;
  final String today;
  final String selectedDate;
  final Map<String, List<DayMeal>> days;
  final ValueChanged<String> onDateSelected;
  final ValueChanged<int> onMonthChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final first = parseIsoDate('$month-01');
    final dayCount = DateTime.utc(first.year, first.month + 1, 0).day;
    final lead = first.weekday - 1;
    final rows = ((lead + dayCount) / 7).ceil();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              key: const ValueKey('tiffin-prev-month'),
              tooltip: 'Previous month',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () => onMonthChanged(-1),
            ),
            Expanded(
              child: Semantics(
                header: true,
                liveRegion: true,
                child: AnimatedSwitcher(
                  duration: tiffinMotion(context),
                  child: Text(
                    '${_monthNames[first.month - 1]} ${first.year}',
                    key: ValueKey(month),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('tiffin-next-month'),
              tooltip: 'Next month',
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () => onMonthChanged(1),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final l in _weekdayLetters)
              Expanded(
                child: ExcludeSemantics(
                  child: Center(
                    child: Text(
                      l,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var r = 0; r < rows; r++)
          Row(
            children: [
              for (var c = 0; c < 7; c++)
                Expanded(child: _cell(r * 7 + c - lead + 1, dayCount)),
            ],
          ),
      ],
    );
  }

  Widget _cell(int day, int dayCount) {
    if (day < 1 || day > dayCount) return const SizedBox(height: _cellHeight);
    final date = '$month-${day.toString().padLeft(2, '0')}';
    return _DayCell(
      key: ValueKey('tiffin-day-$date'),
      day: day,
      date: date,
      isToday: date == today,
      isSelected: date == selectedDate,
      meals: days[date] ?? const [],
      onTap: () => onDateSelected(date),
    );
  }
}

const double _cellHeight = 56;

class _DayCell extends StatelessWidget {
  const _DayCell({
    super.key,
    required this.day,
    required this.date,
    required this.isToday,
    required this.isSelected,
    required this.meals,
    required this.onTap,
  });

  final int day;
  final String date;
  final bool isToday, isSelected;
  final List<DayMeal> meals;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final label = StringBuffer(date);
    if (isToday) label.write(', today');
    if (isSelected) label.write(', selected');
    if (meals.isEmpty) {
      label.write(', no meals');
    } else {
      for (final m in meals) {
        label.write(', ${m.slotName} ${m.status.name}');
      }
    }

    final fg = isSelected ? p.onPrimary : p.ink;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label.toString(),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(TiffinTokens.rControl),
        onTap: onTap,
        child: AnimatedContainer(
          duration: tiffinMotion(context),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: _cellHeight),
          margin: const EdgeInsets.all(2),
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: isSelected
                ? p.primary
                : isToday
                ? p.primarySoft
                : null,
            borderRadius: BorderRadius.circular(TiffinTokens.rControl),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$day',
                style: TextStyle(
                  color: isToday && !isSelected ? p.primary : fg,
                  fontSize: 15,
                  fontWeight: isToday || isSelected
                      ? FontWeight.w800
                      : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 12,
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 1,
                  children: [
                    for (final m in meals)
                      Icon(
                        m.status.icon,
                        size: 12,
                        color: isSelected ? p.onPrimary : m.status.color(p),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
