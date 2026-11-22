import 'tiffin_dates.dart';
import 'tiffin_types.dart';

/// Latest version whose effectiveFrom is not after [date], or null if none.
/// ISO dates compare correctly as strings.
ScheduleVersion? effectiveVersion(List<ScheduleVersion> versions, String date) {
  ScheduleVersion? best;
  for (final v in versions) {
    if (v.effectiveFrom.compareTo(date) > 0) continue;
    if (best == null || v.effectiveFrom.compareTo(best.effectiveFrom) > 0) {
      best = v;
    }
  }
  return best;
}

/// Slots of [date]'s weekday from the effective version, ordered by minutes
/// then sort order. Empty when no version applies.
List<SlotDef> slotsFor(List<ScheduleVersion> versions, String date) {
  final v = effectiveVersion(versions, date);
  final slots = [...?v?.slotsByWeekday[weekdayOf(date)]];
  slots.sort((a, b) {
    final c = a.minutes.compareTo(b.minutes);
    return c != 0 ? c : a.sortOrder.compareTo(b.sortOrder);
  });
  return slots;
}
