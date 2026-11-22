import 'month_view.dart';
import 'tiffin_dates.dart';
import 'tiffin_types.dart';

enum BulkScopeType { all, slots }

class BulkScope {
  const BulkScope({required this.type, this.slotKeys = const {}});

  final BulkScopeType type;

  /// Used only when [type] is [BulkScopeType.slots].
  final Set<String> slotKeys;

  bool includes(String slotKey) =>
      type == BulkScopeType.all || slotKeys.contains(slotKey);
}

/// One meal that a bulk skip would set to Skipped.
class PlannedChange {
  const PlannedChange({
    required this.date,
    required this.slotKey,
    required this.slotName,
    required this.scheduledMinutes,
    required this.periodId,
    this.existing,
  });

  final String date;
  final String slotKey;
  final String slotName;
  final int scheduledMinutes;
  final String periodId;

  /// The stored entry, or null when the meal is only a schedule slot.
  final MealEntry? existing;
}

class BulkPlan {
  const BulkPlan({
    required this.changes,
    required this.takenToOverwrite,
    required this.alreadySkipped,
    required this.datesOutsidePeriods,
  });

  /// Every meal to set Skipped, including Taken ones (also in [takenToOverwrite]).
  final List<PlannedChange> changes;
  final List<PlannedChange> takenToOverwrite;

  /// Meals already Skipped: counted, not changed.
  final int alreadySkipped;
  final List<String> datesOutsidePeriods;

  int get affected => changes.length;
}

/// Plans a bulk skip over start..end (inclusive). An end before start yields an
/// empty plan; range validation belongs to validateBulkRange.
BulkPlan planBulkSkip({
  required String start,
  required String end,
  required BulkScope scope,
  required List<ScheduleVersion> versions,
  required List<Period> periods,
  required List<MealEntry> existing,
}) {
  final changes = <PlannedChange>[];
  final taken = <PlannedChange>[];
  final outside = <String>[];
  var skipped = 0;
  final days = daysBetween(start, end);
  for (var i = 0; i <= days; i++) {
    final date = addDays(start, i);
    Period? period;
    for (final p in periods) {
      if (p.start.compareTo(date) <= 0 && p.end.compareTo(date) >= 0) {
        period = p;
        break;
      }
    }
    if (period == null) {
      outside.add(date);
      continue;
    }
    final dayEntries = [
      for (final e in existing)
        if (e.date == date) e,
    ];
    final meals = buildMonth(date.substring(0, 7), versions, dayEntries)[date]!;
    for (final m in meals) {
      if (!scope.includes(m.slotKey)) continue;
      if (m.status == MealStatus.skipped) {
        skipped++;
        continue;
      }
      MealEntry? entry;
      for (final e in dayEntries) {
        if (e.slotKey == m.slotKey) entry = e;
      }
      final c = PlannedChange(
        date: date,
        slotKey: m.slotKey,
        slotName: m.slotName,
        scheduledMinutes: m.scheduledMinutes,
        periodId: period.id,
        existing: entry,
      );
      changes.add(c);
      if (m.status == MealStatus.taken) taken.add(c);
    }
  }
  return BulkPlan(
    changes: changes,
    takenToOverwrite: taken,
    alreadySkipped: skipped,
    datesOutsidePeriods: outside,
  );
}
