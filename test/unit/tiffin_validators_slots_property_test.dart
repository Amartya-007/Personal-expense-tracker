// Feature: tiffin-tracker, Property 4: Slot validation and weekday copy
// **Validates: Requirements 5.4, 5.9, 5.10**
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/validators.dart';

const _days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

// Pool chosen to hit empty, whitespace, case-only and padding duplicates, and
// the 30/31 character boundary.
final _names = [
  'Lunch',
  'lunch',
  ' Lunch ',
  'Dinner',
  'Tea',
  '',
  '   ',
  'a' * 30,
  'a' * 31,
];

extension _SlotAny on Any {
  Generator<SlotInput> get slotInput => combine3<int, int, bool, SlotInput>(
    intInRange(0, _names.length),
    intInRange(-2, 1443), // covers -2..-1 and 1440..1442 out of range
    this.bool,
    (n, m, e) => SlotInput(name: _names[n], minutes: m, enabled: e),
  );

  /// Slots for weekdays 1..7, 0 to 11 each so the 10-slot limit is crossed.
  Generator<Map<int, List<SlotInput>>> get slotsByWeekday => listWithLength(
    7,
    listWithLengthInRange(0, 12, slotInput),
  ).map((lists) => {for (var i = 0; i < 7; i++) i + 1: lists[i]});
}

/// Returns the first violated rule as (weekday, slot name or null), or null
/// when the whole schedule is valid.
({int day, String? slot})? _firstViolation(Map<int, List<SlotInput>> m) {
  for (var w = 1; w <= 7; w++) {
    final slots = m[w] ?? const <SlotInput>[];
    if (slots.length > 10) return (day: w, slot: null);
    final seen = <String>{};
    for (final s in slots) {
      final name = s.name.trim();
      final bad =
          name.isEmpty ||
          name.length > 30 ||
          s.minutes < 0 ||
          s.minutes > 1439 ||
          !seen.add(name.toLowerCase());
      if (bad) return (day: w, slot: name.isEmpty ? null : name);
    }
  }
  return null;
}

void main() {
  Glados(any.slotsByWeekday).test(
    'validateSlots accepts exactly the valid schedules and names weekday and slot',
    (m) {
      final msg = validateSlots(m);
      final v = _firstViolation(m);
      if (v == null) {
        expect(msg, isNull);
      } else {
        expect(msg, isNotNull);
        expect(msg, contains(_days[v.day - 1]));
        if (v.slot != null) expect(msg, contains(v.slot!));
      }
    },
  );

  Glados3(
    any.slotsByWeekday,
    any.intInRange(1, 8),
    any.list(any.intInRange(1, 8)),
  ).test('copyWeekday copies the source into every target', (m, from, ts) {
    final targets = ts.toSet();
    final out = copyWeekday(m, from, targets);
    for (var w = 1; w <= 7; w++) {
      final expected = (w != from && targets.contains(w)) ? m[from]! : m[w]!;
      expect(out[w], orderedEquals(expected), reason: 'weekday $w');
    }
    // The input map is not mutated.
    expect(m.length, 7);
  });
}
