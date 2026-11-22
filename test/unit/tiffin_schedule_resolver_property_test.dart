// Feature: tiffin-tracker, Property 2: Effective schedule resolution
// **Validates: Requirements 4.6, 4.11, 5.1, 5.2, 5.6, 8.5**
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/schedule_resolver.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

void check(List<ScheduleVersion> versions, String date) {
  final applicable = versions.where((v) => v.effectiveFrom.compareTo(date) <= 0)
      .toList()
    ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));

  final effective = effectiveVersion(versions, date);
  if (applicable.isEmpty) {
    expect(effective, isNull);
    expect(slotsFor(versions, date), isEmpty);
    return;
  }
  expect(effective, same(applicable.last));

  final expected = [...?applicable.last.slotsByWeekday[weekdayOf(date)]]
    ..sort((a, b) {
      final c = a.minutes.compareTo(b.minutes);
      return c != 0 ? c : a.sortOrder.compareTo(b.sortOrder);
    });
  expect(slotsFor(versions, date), expected);
}

void main() {
  Glados2(any.scheduleVersions, any.tiffinDate).test(
    'resolves the latest version not after any date',
    check,
  );

  // Hits the boundary: a date equal to a version's effective-from date.
  Glados2(any.scheduleVersions, any.intInRange(0, 3)).test(
    'a version applies on its own effective-from date',
    (versions, i) {
      final v = versions[i % versions.length];
      expect(effectiveVersion(versions, v.effectiveFrom), same(v));
      check(versions, v.effectiveFrom);
    },
  );
}
