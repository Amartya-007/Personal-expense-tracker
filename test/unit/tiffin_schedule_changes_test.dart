// Feature: tiffin-tracker, Property 3: Schedule changes never touch recorded meals
// **Validates: Requirements 5.7, 5.8, 11.6, 16.3, 17.1, 17.6**
import 'package:glados/glados.dart';
import 'package:mykhata/data/models/tiffin_models.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/domain/tiffin/schedule_resolver.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:mykhata/domain/tiffin/validators.dart';

import '../support/tiffin_test_support.dart';

const _period = Period(
  id: 'per1',
  start: '2024-01-01',
  end: '2027-12-31',
  allocation: 100,
  policy: CreditPolicy(CreditPolicyType.carryAll),
);

const _watched = [
  'tiffin_meal_entries',
  'tiffin_credit_ledger',
  'tiffin_periods',
];

Future<void> _insertEntries(dynamic db, List<MealEntry> entries) async {
  for (final e in entries) {
    await db.insert(
      'tiffin_meal_entries',
      TiffinEntryRow(
        id: e.id,
        providerId: e.providerId,
        periodId: e.periodId,
        entryDate: e.date,
        slotName: e.slotName,
        slotKey: e.slotKey,
        scheduledMinutes: e.scheduledMinutes,
        status: e.status.name,
        actualMinutes: e.actualMinutes,
        statusChangedAt: 0,
        createdAt: 0,
        updatedAt: 0,
      ).toMap(),
    );
  }
}

/// Meals of every date in the month of [date] that is before [before].
List<String> _pastMeals(
  List<ScheduleVersion> versions,
  List<MealEntry> entries,
  String date,
  String before,
) {
  final month = buildMonth(date.substring(0, 7), versions, entries);
  return [
    for (final d in month.entries)
      if (d.key.compareTo(before) < 0)
        for (final m in d.value)
          '${d.key} ${m.slotKey} ${m.scheduledMinutes} ${m.status.name} ${m.persisted}',
  ];
}

Map<int, List<SlotInput>> _inputs(List<List<SlotDef>> days, bool enabled) => {
  for (var i = 0; i < 7; i++)
    if (days[i].isNotEmpty)
      i + 1: [
        for (final s in days[i])
          SlotInput(name: s.name, minutes: s.minutes, enabled: enabled),
      ],
};

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Glados3(
    any.scheduleVersions,
    any.combine3(
      any.tiffinDate,
      any.listWithLength(7, any.weekdaySlots),
      any.bool,
      (d, s, b) => (d, s, b),
    ),
    any.list(any.mealEntry),
  ).test('saving a schedule version leaves entries and past dates unchanged', (
    versions,
    change,
    rawEntries,
  ) async {
    final (effectiveFrom, days, enabled) = change;
    final entries = {for (final e in rawEntries) e.id: e}.values.toList();

    final db = await openTiffinTestDatabase();
    await seedTiffin(db, periods: [_period], versions: versions);
    await _insertEntries(db, entries);
    final repo = TiffinRepository(now: TestClock().call);

    final beforeTables = await snapshotTables(db, _watched);
    final beforeConfig = (await repo.loadConfig())!;

    await repo.saveSchedule(
      effectiveFrom: effectiveFrom,
      byWeekday: _inputs(days, enabled),
    );

    expect(await snapshotTables(db, _watched), equals(beforeTables));

    final afterConfig = (await repo.loadConfig())!;
    final probe = addDays(effectiveFrom, -1);
    expect(
      _pastMeals(afterConfig.versions, entries, probe, effectiveFrom),
      equals(_pastMeals(beforeConfig.versions, entries, probe, effectiveFrom)),
    );
  });

  group('saveSchedule', () {
    late TiffinRepository repo;

    setUp(() async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period]);
      repo = TiffinRepository(now: TestClock().call);
    });

    Future<List<SlotDef>> slotsOn(String date) async =>
        slotsFor((await repo.loadConfig())!.versions, date);

    test('weekdays can have different schedules', () async {
      await repo.saveSchedule(
        effectiveFrom: '2025-01-01',
        byWeekday: {
          1: [const SlotInput(name: 'Lunch', minutes: 780)],
          2: [const SlotInput(name: 'Dinner', minutes: 1200)],
        },
      );
      // 2025-06-16 is a Monday.
      expect((await slotsOn('2025-06-16')).map((s) => s.key), ['lunch']);
      expect((await slotsOn('2025-06-17')).map((s) => s.key), ['dinner']);
      expect(await slotsOn('2025-06-18'), isEmpty);
    });

    test('a weekend can have one meal while weekdays have several', () async {
      await repo.saveSchedule(
        effectiveFrom: '2025-01-01',
        byWeekday: {
          for (var w = 1; w <= 5; w++)
            w: [
              const SlotInput(name: 'Lunch', minutes: 780),
              const SlotInput(name: 'Dinner', minutes: 1200),
            ],
          6: [const SlotInput(name: 'Lunch', minutes: 780)],
          7: [const SlotInput(name: 'Lunch', minutes: 780)],
        },
      );
      expect((await slotsOn('2025-06-16')).length, 2);
      expect((await slotsOn('2025-06-21')).map((s) => s.key), ['lunch']);
      expect((await slotsOn('2025-06-22')).map((s) => s.key), ['lunch']);
    });

    test('meal counts can differ between days', () async {
      await repo.saveSchedule(
        effectiveFrom: '2025-01-01',
        byWeekday: {
          1: [const SlotInput(name: 'A', minutes: 1)],
          2: [
            const SlotInput(name: 'A', minutes: 1),
            const SlotInput(name: 'B', minutes: 2),
          ],
          3: [
            const SlotInput(name: 'A', minutes: 1),
            const SlotInput(name: 'B', minutes: 2),
            const SlotInput(name: 'C', minutes: 3),
          ],
        },
      );
      expect(
        [
          for (final d in ['16', '17', '18'])
            (await slotsOn('2025-06-$d')).length,
        ],
        [1, 2, 3],
      );
    });

    test('an empty schedule saves with no default slots', () async {
      await repo.saveSchedule(effectiveFrom: '2025-01-01', byWeekday: {});
      final config = (await repo.loadConfig())!;
      expect(config.versions, hasLength(1));
      expect(config.slotRows, isEmpty);
      expect(await slotsOn('2025-06-16'), isEmpty);
    });

    test('an earlier entry stays unchanged after a new version', () async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period]);
      repo = TiffinRepository(now: TestClock().call);
      await repo.saveSchedule(
        effectiveFrom: '2025-01-01',
        byWeekday: {
          1: [const SlotInput(name: 'Lunch', minutes: 780)],
        },
      );
      await _insertEntries(db, const [
        MealEntry(
          id: 'e1',
          providerId: 'prov1',
          periodId: 'per1',
          date: '2025-03-03',
          slotName: 'Lunch',
          slotKey: 'lunch',
          scheduledMinutes: 780,
          status: MealStatus.taken,
          actualMinutes: 790,
          statusChangedAt: 0,
          revision: 1,
        ),
      ]);
      final before = await snapshotTables(db, ['tiffin_meal_entries']);

      await repo.saveSchedule(
        effectiveFrom: '2025-04-01',
        byWeekday: {
          1: [const SlotInput(name: 'Lunch', minutes: 720)],
        },
      );

      expect(await snapshotTables(db, ['tiffin_meal_entries']), equals(before));
      expect((await slotsOn('2025-03-03')).single.minutes, 780);
      expect((await slotsOn('2025-04-07')).single.minutes, 720);
    });
  });
}
