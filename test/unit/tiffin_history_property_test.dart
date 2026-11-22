// Feature: tiffin-tracker, Property 19: History filtering and paging
// **Validates: Requirements 11.1, 11.3, 11.8**
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

extension _HistoryAny on Any {
  /// Each bit of the mask switches one filter field on: month, start, end,
  /// status, slot.
  Generator<HistoryFilter> get historyFilter =>
      combine5<String, String, int, MealStatus, int, HistoryFilter>(
        tiffinDate,
        tiffinDate,
        intInRange(0, 32),
        choose(MealStatus.values),
        intInRange(0, defaultSlotKeys.length),
        (d1, d2, mask, status, slot) {
          final lo = d1.compareTo(d2) <= 0 ? d1 : d2;
          final hi = d1.compareTo(d2) <= 0 ? d2 : d1;
          return HistoryFilter(
            month: mask & 1 != 0 ? d1.substring(0, 7) : null,
            start: mask & 2 != 0 ? lo : null,
            end: mask & 4 != 0 ? hi : null,
            status: mask & 8 != 0 ? status : null,
            slotKey: mask & 16 != 0 ? defaultSlotKeys[slot] : null,
          );
        },
      );
}

bool _matches(MealEntry e, HistoryFilter f) =>
    (f.month == null || e.date.startsWith(f.month!)) &&
    (f.start == null || e.date.compareTo(f.start!) >= 0) &&
    (f.end == null || e.date.compareTo(f.end!) <= 0) &&
    (f.status == null || e.status == f.status) &&
    (f.slotKey == null || e.slotKey == f.slotKey);

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Glados3(
    any.list(any.mealEntry),
    any.historyFilter,
    any.intInRange(1, 8),
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'pages concatenate to the filtered list, newest first, no gaps or duplicates',
    (generated, filter, pageSize) async {
      final entries = {for (final e in generated) e.id: e}.values.toList();
      final db = await openTiffinTestDatabase();
      await seedTiffin(
        db,
        periods: [
          Period(
            id: 'per1',
            start: '2024-01-01',
            end: '2027-12-31',
            allocation: 0,
            policy: const CreditPolicy(CreditPolicyType.carryAll),
          ),
        ],
      );
      for (final e in entries) {
        await db.insert('tiffin_meal_entries', {
          'id': e.id,
          'provider_id': e.providerId,
          'period_id': e.periodId,
          'entry_date': e.date,
          'slot_name': e.slotName,
          'slot_key': e.slotKey,
          'scheduled_minutes': e.scheduledMinutes,
          'status': e.status.name,
          'actual_minutes': e.actualMinutes,
          'status_changed_at': 0,
          'revision': 1,
          'created_at': 0,
          'updated_at': 0,
        });
      }

      final expected = entries.where((e) => _matches(e, filter)).toList()
        ..sort((a, b) {
          final c = b.date.compareTo(a.date);
          return c != 0 ? c : b.id.compareTo(a.id);
        });

      final repo = TiffinRepository(now: TestClock().call);
      final got = <MealEntry>[];
      MealEntry? after;
      for (var i = 0; i <= expected.length + 1; i++) {
        final page = await repo.historyPage(
          filter: filter,
          limit: pageSize,
          after: after,
        );
        expect(page.length, lessThanOrEqualTo(pageSize));
        if (page.isEmpty) break;
        got.addAll(page);
        after = page.last;
      }

      expect(got.map((e) => e.id).toList(), equals(expected.map((e) => e.id)));
      expect(got.every((e) => _matches(e, filter)), isTrue);
    },
  );
}
