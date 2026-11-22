// Feature: tiffin-tracker, Property 5: Month view merges entries and schedule
// **Validates: Requirements 4.4, 4.6, 4.7, 4.9, 4.11, 16.6**
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/domain/tiffin/schedule_resolver.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

/// Moves generated entries into [ym] and onto slot keys the schedule also
/// uses ('meal0'..'meal2'), so entries and schedule overlap. Keeps one entry
/// per (date, slot) and gives each a name of its own.
List<MealEntry> intoMonth(String ym, List<MealEntry> raw) {
  final first = parseIsoDate('$ym-01');
  final days = DateTime.utc(first.year, first.month + 1, 0).day;
  final seen = <String>{};
  final out = <MealEntry>[];
  for (var i = 0; i < raw.length; i++) {
    final e = raw[i];
    final date = addDays('$ym-01', i * 7 % days);
    final key = 'meal${defaultSlotKeys.indexOf(e.slotKey)}';
    if (!seen.add('$date|$key')) continue;
    out.add(MealEntry(
      id: 'e_${date}_$key',
      providerId: e.providerId,
      periodId: e.periodId,
      date: date,
      slotName: 'Stored $i',
      slotKey: key,
      scheduledMinutes: e.scheduledMinutes,
      status: e.status,
      actualMinutes: e.actualMinutes,
      statusChangedAt: 0,
      revision: 1,
    ));
  }
  return out;
}

void main() {
  Glados3(any.tiffinDate, any.scheduleVersions, any.list(any.mealEntry)).test(
    'month meals are the entries plus unentered enabled slots, by time',
    (anyDate, versions, raw) {
      final ym = anyDate.substring(0, 7);
      final entries = intoMonth(ym, raw);
      final month = buildMonth(ym, versions, entries);

      final first = parseIsoDate('$ym-01');
      final days = DateTime.utc(first.year, first.month + 1, 0).day;
      expect(month.length, days);

      for (final MapEntry(key: date, value: meals) in month.entries) {
        expect(date.startsWith(ym), isTrue);
        final dayEntries = entries.where((e) => e.date == date).toList();
        final entryKeys = {for (final e in dayEntries) e.slotKey};
        final virtual = slotsFor(versions, date)
            .where((s) => !entryKeys.contains(s.key))
            .toList();

        expect(meals.length, dayEntries.length + virtual.length);

        // Stored entries keep their own name, time and status.
        for (final e in dayEntries) {
          final m = meals.singleWhere((m) => m.entryId == e.id);
          expect(m.persisted, isTrue);
          expect(m.slotKey, e.slotKey);
          expect(m.slotName, e.slotName);
          expect(m.scheduledMinutes, e.scheduledMinutes);
          expect(m.status, e.status);
        }

        // Slots without an entry are Pending and not persisted.
        final virtualMeals = meals.where((m) => m.entryId == null).toList();
        expect(virtualMeals.map((m) => m.slotKey).toSet(),
            virtual.map((s) => s.key).toSet());
        for (final m in virtualMeals) {
          final s = virtual.singleWhere((s) => s.key == m.slotKey);
          expect(m.persisted, isFalse);
          expect(m.status, MealStatus.pending);
          expect(m.slotName, s.name);
          expect(m.scheduledMinutes, s.minutes);
        }

        // Ordered by time, then slot key.
        for (var i = 1; i < meals.length; i++) {
          final a = meals[i - 1], b = meals[i];
          final c = a.scheduledMinutes.compareTo(b.scheduledMinutes);
          expect(c < 0 || (c == 0 && a.slotKey.compareTo(b.slotKey) <= 0),
              isTrue);
        }

        // No entries and no enabled slots: no meals.
        if (dayEntries.isEmpty && slotsFor(versions, date).isEmpty) {
          expect(meals, isEmpty);
        }
      }
    },
  );
}
