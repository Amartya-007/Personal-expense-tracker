// Feature: tiffin-tracker, Property 10: Monthly statistics
// **Validates: Requirements 3.2, 3.3**
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

const _month = '2025-03';

class _Case {
  const _Case(this.versions, this.entries);

  final List<ScheduleVersion> versions;
  final List<MealEntry> entries;

  @override
  String toString() => '_Case(versions: ${versions.length}, entries: ${entries.length})';
}

extension on Any {
  /// Schedule versions plus entries on days of [_month] (one per day and slot).
  Generator<_Case> get monthCase {
    final entry = combine4<int, int, MealStatus, int, MealEntry>(
      intInRange(0, 31),
      intInRange(0, defaultSlotKeys.length),
      choose(MealStatus.values),
      dayMinutes,
      (day, slot, status, minutes) {
        final date = addDays('$_month-01', day);
        final key = defaultSlotKeys[slot];
        return MealEntry(
          id: 'e_${date}_$key',
          providerId: 'prov1',
          periodId: 'per1',
          date: date,
          slotName: key,
          slotKey: key,
          scheduledMinutes: minutes,
          status: status,
          actualMinutes: status == MealStatus.taken ? minutes : null,
          statusChangedAt: 0,
          revision: 1,
        );
      },
    );
    return combine2<List<ScheduleVersion>, List<MealEntry>, _Case>(
      scheduleVersions,
      listWithLengthInRange(0, 80, entry),
      (v, e) => _Case(v, {for (final x in e) x.id: x}.values.toList()),
    );
  }
}

void main() {
  Glados(any.monthCase).test('stats match counts of non-cancelled meals; percent is rounded and within 0..100', (c) {
    final month = buildMonth(_month, c.versions, c.entries);
    final stats = monthStats(month);
    final meals = [for (final d in month.values) ...d];
    int count(MealStatus s) => meals.where((m) => m.status == s).length;

    final scheduled = meals.where((m) => m.status != MealStatus.cancelled).length;
    final taken = count(MealStatus.taken);
    final skipped = count(MealStatus.skipped);

    expect(stats.scheduled, scheduled);
    expect(stats.taken, taken);
    expect(stats.skipped, skipped);
    expect(stats.pending, scheduled - taken - skipped);
    expect(stats.pending, count(MealStatus.pending));
    expect(
      stats.percent,
      scheduled == 0 ? 0 : (100 * taken / scheduled).round(),
    );
    expect(stats.percent, inInclusiveRange(0, 100));
  });
}
