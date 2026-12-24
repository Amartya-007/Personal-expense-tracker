import 'schedule_resolver.dart';
import 'tiffin_dates.dart';
import 'tiffin_types.dart';

/// One meal on one day: a stored entry, or a virtual enabled slot with no entry.
class DayMeal {
  const DayMeal({
    required this.slotKey,
    required this.slotName,
    required this.scheduledMinutes,
    required this.status,
    this.entryId,
    required this.persisted,
  });

  final String slotKey;
  final String slotName;
  final int scheduledMinutes;
  final MealStatus status;
  final String? entryId;
  final bool persisted;
}

/// Meals for every day of [yearMonth] ('YYYY-MM'), keyed by 'YYYY-MM-DD'.
/// Each day holds all entries of that date plus enabled schedule slots that
/// have no entry, sorted by scheduled minutes then slot key.
Map<String, List<DayMeal>> buildMonth(
  String yearMonth,
  List<ScheduleVersion> versions,
  List<MealEntry> entries,
) {
  final first = parseIsoDate('$yearMonth-01');
  final count = DateTime.utc(first.year, first.month + 1, 0).day;
  final byDate = <String, List<MealEntry>>{};
  for (final e in entries) {
    (byDate[e.date] ??= []).add(e);
  }
  final out = <String, List<DayMeal>>{};
  for (var i = 0; i < count; i++) {
    final date = addDays('$yearMonth-01', i);
    final dayEntries = byDate[date] ?? const <MealEntry>[];
    final meals = <DayMeal>[
      for (final e in dayEntries)
        DayMeal(
          slotKey: e.slotKey,
          slotName: e.slotName,
          scheduledMinutes: e.scheduledMinutes,
          status: e.status,
          entryId: e.id,
          persisted: true,
        ),
    ];
    final have = {for (final e in dayEntries) e.slotKey};
    for (final s in slotsFor(versions, date)) {
      if (have.contains(s.key)) continue;
      meals.add(DayMeal(
        slotKey: s.key,
        slotName: s.name,
        scheduledMinutes: s.minutes,
        status: MealStatus.pending,
        persisted: false,
      ));
    }
    meals.sort((a, b) {
      final c = a.scheduledMinutes.compareTo(b.scheduledMinutes);
      return c != 0 ? c : a.slotKey.compareTo(b.slotKey);
    });
    out[date] = meals;
  }
  return out;
}

class MonthStats {
  const MonthStats({
    required this.scheduled,
    required this.taken,
    required this.skipped,
    required this.pending,
    required this.percent,
  });

  final int scheduled, taken, skipped, pending, percent;
}

/// Cancelled meals are excluded from `scheduled`. `pending` is the remainder.
MonthStats monthStats(Map<String, List<DayMeal>> month) {
  var scheduled = 0, taken = 0, skipped = 0;
  for (final meals in month.values) {
    for (final m in meals) {
      if (m.status == MealStatus.cancelled) continue;
      scheduled++;
      if (m.status == MealStatus.taken) taken++;
      if (m.status == MealStatus.skipped) skipped++;
    }
  }
  // Integer round-half-up of 100 * taken / scheduled (values are non-negative).
  final percent =
      scheduled == 0 ? 0 : (200 * taken + scheduled) ~/ (2 * scheduled);
  return MonthStats(
    scheduled: scheduled,
    taken: taken,
    skipped: skipped,
    pending: scheduled - taken - skipped,
    percent: percent,
  );
}

/// Actual minus scheduled minutes; null unless the entry is Taken with a time.
int? actualDeltaMinutes(MealEntry e) {
  final a = e.actualMinutes;
  if (e.status != MealStatus.taken || a == null) return null;
  return a - e.scheduledMinutes;
}
