import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../widgets/app_card.dart';

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July',
  'August', 'September', 'October', 'November', 'December',
];
const _weekdayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

/// Monthly tiffin calendar. Pure presentation: all data comes in as
/// parameters and every change goes out through a callback.
///
/// [month] is 'YYYY-MM'; [today] and [selectedDate] are 'YYYY-MM-DD'.
/// [days] is the output of `buildMonth` (dates without meals may be absent).
/// [onMonthChanged] receives -1 (previous) or +1 (next).
/// Day cells carry `ValueKey('tiffin-day-YYYY-MM-DD')`.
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
    final lead = first.weekday - 1; // Monday-first grid
    final rows = ((lead + dayCount) / 7).ceil();

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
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
                  child: Text(
                    '${_monthNames[first.month - 1]} ${first.year}',
                    textAlign: TextAlign.center,
                    style: AppText.title(p.ink),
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
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              for (final l in _weekdayLetters)
                Expanded(
                  child: ExcludeSemantics(
                    child: Center(
                      child: Text(
                        l,
                        style: AppText.overline(p.muted).copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          for (var r = 0; r < rows; r++)
            Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: _cell(context, r * 7 + c - lead + 1, dayCount),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, int day, int dayCount) {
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

const double _cellHeight = 60;
const double _glyph = 11;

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

    final decoration = BoxDecoration(
      color: isToday ? p.primarySoft : null,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      border: isSelected ? Border.all(color: p.primary, width: 2) : null,
    );

    return Semantics(
      button: true,
      selected: isSelected,
      label: label.toString(),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: onTap,
        child: Container(
          height: _cellHeight,
          margin: const EdgeInsets.all(1),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          decoration: decoration,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$day',
                style: AppText.bodyStrong(
                  isToday
                      ? p.primary
                      : isSelected
                          ? p.primary
                          : p.ink,
                ).copyWith(
                  fontWeight: isToday || isSelected ? FontWeight.bold : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 2,
                runSpacing: 2,
                children: [for (final m in meals) _indicator(p, m.status)],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _indicator(AppPalette p, MealStatus s) {
    final (icon, color) = switch (s) {
      MealStatus.taken => (Icons.check_circle_rounded, p.income),
      MealStatus.skipped => (Icons.skip_next_rounded, p.expense),
      MealStatus.pending => (Icons.radio_button_unchecked_rounded, p.muted),
      MealStatus.cancelled => (Icons.block_rounded, p.secondary),
    };
    return Icon(icon, size: _glyph, color: color);
  }
}
