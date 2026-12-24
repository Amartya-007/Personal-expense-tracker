// Unit tests for bulk skip: planning, Taken protection, undo and edits.
// Requirements 8.4, 8.8, 8.9, 8.10, 8.11, 8.14, 17.4.
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/bulk_skip_planner.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;

import '../support/tiffin_test_support.dart';

const _period = Period(
  id: 'per1',
  start: '2025-01-01',
  end: '2025-12-31',
  allocation: 50,
  policy: CreditPolicy(CreditPolicyType.carryAll),
);

SlotDef _slot(String key, int minutes, int order) =>
    SlotDef(name: key, key: key, minutes: minutes, sortOrder: order);

// Different schedule per weekday (1 = Monday). Thursday and Sunday have no meals.
final _version = ScheduleVersion(
  id: 'v0',
  effectiveFrom: '2024-01-01',
  slotsByWeekday: {
    1: [_slot('breakfast', 480, 0), _slot('lunch', 720, 1)],
    2: [_slot('dinner', 1200, 0)],
    3: [_slot('breakfast', 480, 0)],
    6: [_slot('lunch', 720, 0)],
  },
);

const _all = BulkScope(type: BulkScopeType.all);

// 2025-01-06 is a Monday, 2025-01-12 the following Sunday.
const _mon = '2025-01-06';
const _sun = '2025-01-12';
// 2025-01-09 is a Thursday: nothing scheduled.
const _thu = '2025-01-09';

Future<Map<String, Map<String, Object?>>> _entries(dynamic db) async {
  final rows = await db.rawQuery(
    'SELECT entry_date, slot_key, status, actual_minutes, '
    'remembered_actual_minutes, reason, revision FROM tiffin_meal_entries',
  );
  return {
    for (final r in rows)
      '${r['entry_date']}|${r['slot_key']}': Map<String, Object?>.of(r),
  };
}

Future<int> _balance(dynamic db) async => (Sqflite.firstIntValue(
  await db.rawQuery(
    'SELECT COALESCE(SUM(amount), 0) FROM tiffin_credit_ledger '
    'WHERE period_id = ?',
    [_period.id],
  ),
))!;

void main() {
  tearDownAll(closeTiffinTestDatabase);

  late dynamic db;
  late TiffinRepository repo;

  setUp(() async {
    db = await openTiffinTestDatabase();
    await seedTiffin(db, periods: [_period], versions: [_version]);
    repo = TiffinRepository(now: TestClock().call);
  });

  Future<String> apply(
    BulkPlan plan, {
    bool overwrite = false,
    String start = _mon,
    String end = _sun,
    BulkScope scope = _all,
    String? reason = 'Trip',
  }) => repo.applyBulkSkip(
    plan: plan,
    overwriteTaken: overwrite,
    start: start,
    end: end,
    scope: scope,
    reason: reason,
  );

  Future<BulkPlan> preview({
    String start = _mon,
    String end = _sun,
    BulkScope scope = _all,
  }) => repo.previewBulkSkip(start: start, end: end, scope: scope);

  test('range across weekdays follows each weekday schedule', () async {
    final plan = await preview();
    final keys = plan.changes.map((c) => '${c.date}|${c.slotKey}').toList();
    expect(
      keys,
      unorderedEquals([
        '2025-01-06|breakfast',
        '2025-01-06|lunch',
        '2025-01-07|dinner',
        '2025-01-08|breakfast',
        '2025-01-11|lunch',
      ]),
    );
    expect(plan.takenToOverwrite, isEmpty);
    expect(plan.datesOutsidePeriods, isEmpty);

    await apply(plan);
    final entries = await _entries(db);
    expect(entries.keys, unorderedEquals(keys));
    expect(entries.values.every((e) => e['status'] == 'skipped'), isTrue);
    expect(entries.values.every((e) => e['reason'] == 'Trip'), isTrue);
  });

  test('slot scope only skips the chosen slots', () async {
    const scope = BulkScope(type: BulkScopeType.slots, slotKeys: {'lunch'});
    final plan = await preview(scope: scope);
    await apply(plan, scope: scope);
    expect(
      (await _entries(db)).keys,
      unorderedEquals(['2025-01-06|lunch', '2025-01-11|lunch']),
    );
  });

  group('Taken protection', () {
    setUp(() async {
      await repo.setMealStatus(
        date: _mon,
        slotKey: 'breakfast',
        status: MealStatus.taken,
        actualMinutes: 600,
      );
    });

    test('plan lists the Taken meal for confirmation', () async {
      final plan = await preview();
      expect(plan.takenToOverwrite, hasLength(1));
      expect(plan.takenToOverwrite.single.slotKey, 'breakfast');
      expect(plan.changes, hasLength(5));
    });

    test('declined overwrite leaves the Taken meal unchanged', () async {
      final plan = await preview();
      final balanceBefore = await _balance(db);
      await apply(plan, overwrite: false);

      final entries = await _entries(db);
      expect(entries['$_mon|breakfast']!['status'], 'taken');
      expect(entries['$_mon|breakfast']!['actual_minutes'], 600);
      expect(entries.length, 5);
      expect(
        entries.entries
            .where((e) => e.key != '$_mon|breakfast')
            .every((e) => e.value['status'] == 'skipped'),
        isTrue,
      );
      expect(await _balance(db), balanceBefore);
    });

    test(
      'confirmed overwrite skips the Taken meal and returns credit',
      () async {
        final plan = await preview();
        final balanceBefore = await _balance(db);
        await apply(plan, overwrite: true);

        final entries = await _entries(db);
        expect(entries['$_mon|breakfast']!['status'], 'skipped');
        expect(entries['$_mon|breakfast']!['reason'], 'Trip');
        expect(await _balance(db), balanceBefore + 1);
      },
    );
  });

  test('undo restores entries and balance', () async {
    await repo.setMealStatus(
      date: _mon,
      slotKey: 'breakfast',
      status: MealStatus.taken,
      actualMinutes: 600,
    );
    final entriesBefore = await _entries(db);
    final balanceBefore = await _balance(db);

    final id = await apply(await preview(), overwrite: true);
    final result = await repo.undoBulk(id);

    expect(result.restored, 5);
    expect(result.leftUnchanged, 0);
    // Revisions only go up, so restored rows keep a higher revision.
    Map<String, Map<String, Object?>> noRev(
      Map<String, Map<String, Object?>> m,
    ) => {
      for (final e in m.entries) e.key: {...e.value}..remove('revision'),
    };
    expect(noRev(await _entries(db)), equals(noRev(entriesBefore)));
    expect(await _balance(db), balanceBefore);
  });

  test('undo after an edit leaves the edited entry as it is', () async {
    final id = await apply(await preview());
    await repo.setMealStatus(
      date: _mon,
      slotKey: 'lunch',
      status: MealStatus.taken,
      actualMinutes: 700,
    );

    final result = await repo.undoBulk(id);

    expect(result.restored, 4);
    expect(result.leftUnchanged, 1);
    final entries = await _entries(db);
    expect(entries['$_mon|lunch']!['status'], 'taken');
    expect(entries['$_mon|lunch']!['actual_minutes'], 700);
    expect(entries.length, 1);
  });

  test('zero-meal range affects nothing', () async {
    final plan = await preview(start: _thu, end: _thu);
    expect(plan.changes, isEmpty);
    expect(plan.affected, 0);

    await apply(plan, start: _thu, end: _thu);
    expect(await _entries(db), isEmpty);
  });

  group('range limit', () {
    test('366 days is accepted', () async {
      final plan = await preview(start: '2025-01-01', end: '2026-01-01');
      expect(plan.changes, isNotEmpty);
    });

    test('367 days is rejected', () async {
      expect(
        preview(start: '2025-01-01', end: '2026-01-02'),
        throwsA(isA<TiffinException>()),
      );
    });

    test('end before start is rejected', () async {
      expect(preview(start: _sun, end: _mon), throwsA(isA<TiffinException>()));
    });
  });

  test('dates outside periods are listed and skipped', () async {
    // 2024-12-30 and 2024-12-31 precede the period; 2025-01-01 is a Wednesday.
    final plan = await preview(start: '2024-12-30', end: '2025-01-02');
    expect(plan.datesOutsidePeriods, ['2024-12-30', '2024-12-31']);
    expect(plan.changes.map((c) => '${c.date}|${c.slotKey}'), [
      '2025-01-01|breakfast',
    ]);

    await apply(plan, start: '2024-12-30', end: '2025-01-02');
    expect((await _entries(db)).keys, ['2025-01-01|breakfast']);
  });

  test('individual edit of a bulk-created entry works', () async {
    await apply(await preview());
    final skipped = await _entries(db);
    final balanceAfterBulk = await _balance(db);

    await repo.setMealStatus(
      date: _mon,
      slotKey: 'breakfast',
      status: MealStatus.taken,
      actualMinutes: 610,
    );

    final entries = await _entries(db);
    expect(entries['$_mon|breakfast']!['status'], 'taken');
    expect(entries['$_mon|breakfast']!['actual_minutes'], 610);
    expect(
      entries['$_mon|breakfast']!['revision'] as int,
      greaterThan(skipped['$_mon|breakfast']!['revision'] as int),
    );
    expect(await _balance(db), balanceAfterBulk - 1);
    for (final k in skipped.keys.where((k) => k != '$_mon|breakfast')) {
      expect(entries[k], equals(skipped[k]), reason: k);
    }
  });
}
