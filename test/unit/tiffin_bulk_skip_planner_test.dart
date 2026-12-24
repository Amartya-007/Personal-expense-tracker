// Property 13: Bulk skip planning and validation.
// glados re-exports package:test, so flutter_test is not imported here.
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/bulk_skip_planner.dart';
import 'package:mykhata/domain/tiffin/schedule_resolver.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:mykhata/domain/tiffin/validators.dart';

import '../support/tiffin_test_support.dart';

// Schedule slots are meal0..meal3; 'breakfast' only ever comes from an entry.
const _keys = ['meal0', 'meal1', 'meal2', 'meal3', 'breakfast'];

class _Case {
  _Case(this.start, this.end, this.scope, this.versions, this.periods, this.entries);

  final String start, end;
  final BulkScope scope;
  final List<ScheduleVersion> versions;
  final List<Period> periods;
  final List<MealEntry> entries;

  @override
  String toString() =>
      '$start..$end scope=${scope.type.name}${scope.slotKeys} '
      'periods=${periods.map((p) => '${p.start}..${p.end}').toList()} '
      'entries=${entries.map((e) => '${e.date}/${e.slotKey}/${e.status.name}').toList()}';
}

final _caseGen = any.combine2<
  List<dynamic>,
  List<dynamic>,
  _Case
>(
  any.combine5<String, int, List<ScheduleVersion>, List<List<int>>, List<List<int>>, List<dynamic>>(
    any.tiffinDate,
    any.intInRange(0, 40),
    any.scheduleVersions,
    // period: [startOffset + 5, length]
    any.listWithLengthInRange(0, 4, any.listWithLength(2, any.intInRange(0, 46))),
    // entry: [dayOffset, slot, status]
    any.listWithLengthInRange(0, 25, any.listWithLength(3, any.intInRange(0, 50))),
    (s, len, v, p, e) => [s, len, v, p, e],
  ),
  any.combine2<bool, List<int>, List<dynamic>>(
    any.bool,
    any.listWithLengthInRange(0, 4, any.intInRange(0, _keys.length)),
    (all, idx) => [all, idx],
  ),
  (a, b) {
    final start = a[0] as String;
    final len = a[1] as int;
    final end = addDays(start, len);
    final periods = [
      for (final (i, p) in (a[3] as List<List<int>>).indexed)
        Period(
          id: 'p$i',
          start: addDays(start, p[0] - 5),
          end: addDays(start, p[0] - 5 + p[1] % 30),
          allocation: 10,
          policy: const CreditPolicy(CreditPolicyType.carryAll),
        ),
    ];
    // One entry per (date, slot), as the unique constraint requires.
    final entries = <String, MealEntry>{};
    for (final e in a[4] as List<List<int>>) {
      final date = addDays(start, e[0] % (len + 1));
      final key = _keys[e[1] % _keys.length];
      entries['$date/$key'] = MealEntry(
        id: 'e_${date}_$key',
        providerId: 'prov1',
        periodId: 'p0',
        date: date,
        slotName: key,
        slotKey: key,
        scheduledMinutes: 480,
        status: MealStatus.values[e[2] % MealStatus.values.length],
        statusChangedAt: 0,
        revision: 1,
      );
    }
    final scope = (b[0] as bool)
        ? const BulkScope(type: BulkScopeType.all)
        : BulkScope(
            type: BulkScopeType.slots,
            slotKeys: {for (final i in b[1] as List<int>) _keys[i]},
          );
    return _Case(start, end, scope, a[2] as List<ScheduleVersion>, periods, entries.values.toList());
  },
);

void main() {
  // **Validates: Requirements 8.4, 8.5, 8.11, 8.15**
  Glados(_caseGen, ExploreConfig(numRuns: 100)).test(
    'Property 13: plan is exactly the in-scope, non-Skipped meals on covered dates',
    (c) {
      final plan = planBulkSkip(
        start: c.start,
        end: c.end,
        scope: c.scope,
        versions: c.versions,
        periods: c.periods,
        existing: c.entries,
      );

      final expected = <String>{}, expectedTaken = <String>{};
      final outside = <String>[];
      var skipped = 0;
      for (var i = 0; i <= daysBetween(c.start, c.end); i++) {
        final date = addDays(c.start, i);
        if (!c.periods.any((p) => p.start.compareTo(date) <= 0 && p.end.compareTo(date) >= 0)) {
          outside.add(date);
          continue;
        }
        final byKey = {
          for (final e in c.entries)
            if (e.date == date) e.slotKey: e.status,
        };
        // Slots defined by the schedule or by an entry, nothing else.
        for (final k in {...slotsFor(c.versions, date).map((s) => s.key), ...byKey.keys}) {
          if (!c.scope.includes(k)) continue;
          final status = byKey[k] ?? MealStatus.pending;
          if (status == MealStatus.skipped) {
            skipped++;
          } else {
            expected.add('$date/$k');
            if (status == MealStatus.taken) expectedTaken.add('$date/$k');
          }
        }
      }

      String id(PlannedChange x) => '${x.date}/${x.slotKey}';
      final got = plan.changes.map(id).toList();
      expect(got.length, got.toSet().length, reason: 'no duplicate changes');
      expect(got.toSet(), expected);
      expect(plan.takenToOverwrite.map(id).toSet(), expectedTaken);
      expect(plan.alreadySkipped, skipped);
      expect(plan.datesOutsidePeriods, outside);
      expect(plan.affected, expected.length);
    },
  );

  // **Validates: Requirements 8.10**
  Glados2(any.tiffinDate, any.intInRange(-5, 400), ExploreConfig(numRuns: 100)).test(
    'Property 13: range is rejected when end precedes start or it spans over 366 days',
    (start, offset) {
      final end = addDays(start, offset);
      final valid = offset >= 0 && offset + 1 <= 366;
      expect(validateBulkRange(start, end) == null, valid);
    },
  );
}
