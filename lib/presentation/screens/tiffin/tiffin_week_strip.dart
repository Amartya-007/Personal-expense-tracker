import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import 'tiffin_design.dart';

const _weekdayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Compact Monday-to-Sunday strip. Selecting a day updates the meal list
/// below without leaving the screen. Chevrons, swipe and a "Today" action
/// move between weeks; "Month" opens the full calendar.
class TiffinWeekStrip extends StatelessWidget {
  const TiffinWeekStrip({
    super.key,
    required this.selectedDate,
    required this.today,
    required this.days,
    required this.onSelect,
    required this.onOpenMonth,
  });

  final String selectedDate;
  final String today;
  final Map<String, List<DayMeal>> days;
  final ValueChanged<String> onSelect;
  final VoidCallback onOpenMonth;

  static String weekStart(String date) =>
      addDays(date, -(parseIsoDate(date).weekday - 1));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final start = weekStart(selectedDate);
    final end = addDays(start, 6);
    final fmt = DateFormat('d MMM');
    final title =
        '${fmt.format(parseIsoDate(start))} – ${fmt.format(parseIsoDate(end))}';
    // Same weekday in the neighbouring week keeps the selection stable.
    void shift(int weeks) => onSelect(addDays(selectedDate, 7 * weeks));

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() < 200) return;
        shift(v < 0 ? 1 : -1);
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
        decoration: tiffinSurface(p),
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('tiffin-prev-week'),
                  tooltip: 'Previous week',
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: () => shift(-1),
                ),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        title,
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('tiffin-next-week'),
                  tooltip: 'Next week',
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: () => shift(1),
                ),
                IconButton(
                  key: const ValueKey('tiffin-open-month'),
                  tooltip: 'Open calendar',
                  icon: const Icon(Icons.calendar_month_outlined),
                  onPressed: onOpenMonth,
                ),
              ],
            ),
            AnimatedSwitcher(
              duration: tiffinMotion(context),
              child: Row(
                key: ValueKey(start),
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(child: _cell(context, addDays(start, i), i)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, String date, int index) {
    final meals = days[date] ?? const <DayMeal>[];
    return _WeekCell(
      key: ValueKey('tiffin-week-day-$date'),
      date: date,
      weekday: _weekdayShort[index],
      isToday: date == today,
      isSelected: date == selectedDate,
      meals: meals,
      onTap: () => onSelect(date),
    );
  }
}

class _WeekCell extends StatelessWidget {
  const _WeekCell({
    super.key,
    required this.date,
    required this.weekday,
    required this.isToday,
    required this.isSelected,
    required this.meals,
    required this.onTap,
  });

  final String date, weekday;
  final bool isToday, isSelected;
  final List<DayMeal> meals;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final day = parseIsoDate(date).day;
    final label = StringBuffer(
      DateFormat('EEEE d MMMM').format(parseIsoDate(date)),
    );
    if (isToday) label.write(', today');
    if (meals.isEmpty) {
      label.write(', no meals');
    } else {
      for (final m in meals) {
        label.write(', ${m.slotName} ${m.status.label}');
      }
    }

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
          constraints: const BoxConstraints(minHeight: 76),
          margin: const EdgeInsets.symmetric(horizontal: 1),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? p.primary
                : isToday
                ? p.primarySoft
                : null,
            borderRadius: BorderRadius.circular(TiffinTokens.rControl + 2),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                weekday,
                style: TextStyle(
                  color: isSelected ? p.onPrimary : p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$day',
                style: TextStyle(
                  color: isSelected
                      ? p.onPrimary
                      : isToday
                      ? p.primary
                      : p.ink,
                  fontSize: 17,
                  fontWeight: isSelected || isToday
                      ? FontWeight.w800
                      : FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 10,
                child: Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    for (final m in meals)
                      Icon(
                        m.status.icon,
                        size: 10,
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
