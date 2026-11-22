// Pure validators for the Tiffin tracker. Each returns null when valid,
// otherwise a user-facing message.
import 'tiffin_dates.dart';
import 'tiffin_types.dart';

const int maxAllocation = 9999;
const int maxCap = 9999;
const int maxExpiryDays = 3650;
const int maxReasonLength = 200;
const int maxBulkRangeDays = 366;
const int maxSlotNameLength = 30;
const int maxProviderNameLength = 60;
const int maxSlotsPerWeekday = 10;

const _weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String _weekdayName(int w) => _weekdayNames[w - 1];

/// Slot as typed in the schedule editor, before it becomes a [SlotDef].
class SlotInput {
  const SlotInput({
    required this.name,
    required this.minutes,
    this.enabled = true,
  });

  final String name;
  final int minutes;
  final bool enabled;
}

String? validateAllocation(int v) => (v < 0 || v > maxAllocation)
    ? 'Meal allocation must be between 0 and $maxAllocation.'
    : null;

String? validateReason(String? s) =>
    (s != null && s.trim().length > maxReasonLength)
    ? 'Reason must be at most $maxReasonLength characters.'
    : null;

String? validateProviderName(String s) {
  final n = s.trim().length;
  return (n < 1 || n > maxProviderNameLength)
      ? 'Provider name must be 1 to $maxProviderNameLength characters.'
      : null;
}

String? validatePeriod(
  String start,
  String end,
  List<Period> others, {
  String? editingId,
}) {
  try {
    parseIsoDate(start);
    parseIsoDate(end);
  } on FormatException {
    return 'Enter valid start and end dates.';
  }
  if (end.compareTo(start) < 0) {
    return 'End date must not be before the start date.';
  }
  for (final p in others) {
    if (p.id == editingId) continue;
    if (start.compareTo(p.end) <= 0 && end.compareTo(p.start) >= 0) {
      return 'These dates overlap the period ${p.start} to ${p.end}.';
    }
  }
  return null;
}

String? validateSlots(Map<int, List<SlotInput>> byWeekday) {
  for (var w = 1; w <= 7; w++) {
    final slots = byWeekday[w] ?? const <SlotInput>[];
    final day = _weekdayName(w);
    if (slots.length > maxSlotsPerWeekday) {
      return '$day can have at most $maxSlotsPerWeekday meals.';
    }
    final seen = <String>{};
    for (final s in slots) {
      final name = s.name.trim();
      if (name.isEmpty) return '$day has a meal with no name.';
      if (name.length > maxSlotNameLength) {
        return '$day: meal "$name" is longer than $maxSlotNameLength characters.';
      }
      if (s.minutes < 0 || s.minutes > 1439) {
        return '$day: meal "$name" has an invalid time.';
      }
      if (!seen.add(name.toLowerCase())) {
        return '$day has more than one meal named "$name".';
      }
    }
  }
  return null;
}

String? validatePolicy(CreditPolicy p) {
  final v = p.value;
  switch (p.type) {
    case CreditPolicyType.carryCapped:
      return (v == null || v < 1 || v > maxCap)
          ? 'Maximum carried balance must be between 1 and $maxCap.'
          : null;
    case CreditPolicyType.expireAfterDays:
      return (v == null || v < 1 || v > maxExpiryDays)
          ? 'Expiry days must be between 1 and $maxExpiryDays.'
          : null;
    case CreditPolicyType.carryAll:
    case CreditPolicyType.noCarry:
      return null;
  }
}

String? validateBulkRange(String start, String end) {
  try {
    parseIsoDate(start);
    parseIsoDate(end);
  } on FormatException {
    return 'Enter valid start and end dates.';
  }
  if (end.compareTo(start) < 0) {
    return 'End date must not be before the start date.';
  }
  if (daysBetween(start, end) + 1 > maxBulkRangeDays) {
    return 'The range can cover at most $maxBulkRangeDays days.';
  }
  return null;
}

/// Returns a copy of [byWeekday] where every weekday in [targets] holds the
/// slots of [from]. The source and unlisted weekdays are unchanged.
Map<int, List<SlotInput>> copyWeekday(
  Map<int, List<SlotInput>> byWeekday,
  int from,
  Set<int> targets,
) {
  final source = byWeekday[from] ?? const <SlotInput>[];
  return {
    for (var w = 1; w <= 7; w++)
      if (w != from && targets.contains(w))
        w: List<SlotInput>.of(source)
      else if (byWeekday.containsKey(w))
        w: byWeekday[w]!,
  };
}
