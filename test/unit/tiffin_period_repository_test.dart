// Unit tests for period rules in TiffinRepository.
// Validates: Requirements 10.10, 12.3, 12.4, 12.5, 12.6
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/tiffin_test_support.dart';

Matcher _tiffinError(String text) => throwsA(
  isA<TiffinException>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  late Database db;
  late TiffinRepository repo;

  Future<int> count(String table, [String? where, List<Object?>? args]) async =>
      Sqflite.firstIntValue(
        await db.rawQuery(
          'SELECT COUNT(*) FROM $table${where == null ? '' : ' WHERE $where'}',
          args,
        ),
      )!;

  setUp(() async {
    db = await openTiffinTestDatabase();
    repo = TiffinRepository(now: TestClock().call);
    await seedTiffin(
      db,
      periods: const [
        Period(
          id: 'p1',
          start: '2025-06-01',
          end: '2025-06-10',
          allocation: 10,
          policy: CreditPolicy(CreditPolicyType.carryAll),
        ),
        Period(
          id: 'p2',
          start: '2025-06-11',
          end: '2025-06-30',
          allocation: 10,
          policy: CreditPolicy(CreditPolicyType.carryAll),
        ),
      ],
      versions: [
        ScheduleVersion(
          id: 'v1',
          effectiveFrom: '2025-01-01',
          slotsByWeekday: {
            for (var d = 1; d <= 7; d++)
              d: const [
                SlotDef(
                  name: 'Lunch',
                  key: 'lunch',
                  minutes: 720,
                  sortOrder: 0,
                ),
              ],
          },
        ),
      ],
    );
  });

  tearDown(closeTiffinTestDatabase);

  test('createPeriod rejects dates overlapping an existing period', () async {
    await expectLater(
      repo.createPeriod(start: '2025-06-10', end: '2025-06-12', allocation: 5),
      _tiffinError('overlap'),
    );
    expect(await count('tiffin_periods'), 2);
  });

  test('createPeriod rejects end before start', () async {
    await expectLater(
      repo.createPeriod(start: '2025-07-05', end: '2025-07-01', allocation: 5),
      _tiffinError('End date must not be before'),
    );
    expect(await count('tiffin_periods'), 2);
  });

  test('updatePeriod rejects overlap and end before start', () async {
    await expectLater(
      repo.updatePeriod('p1', end: '2025-06-11'),
      _tiffinError('overlap'),
    );
    await expectLater(
      repo.updatePeriod('p1', start: '2025-06-09', end: '2025-06-08'),
      _tiffinError('End date must not be before'),
    );
  });

  test(
    'updatePeriod rejects a range that leaves entries outside, with count',
    () async {
      await repo.setMealStatus(
        date: '2025-06-02',
        slotKey: 'lunch',
        status: MealStatus.taken,
        actualMinutes: 700,
      );
      await repo.setMealStatus(
        date: '2025-06-03',
        slotKey: 'lunch',
        status: MealStatus.skipped,
      );
      await expectLater(
        repo.updatePeriod('p1', start: '2025-06-04'),
        _tiffinError('2 recorded meals would fall outside'),
      );
      final row = await db.query('tiffin_periods', where: "id = 'p1'");
      expect(row.single['start_date'], '2025-06-01');
    },
  );

  test('deletePeriod removes its entries, ledger and bulk rows only', () async {
    await repo.setMealStatus(
      date: '2025-06-02',
      slotKey: 'lunch',
      status: MealStatus.taken,
      actualMinutes: 700,
    );
    await repo.setMealStatus(
      date: '2025-06-12',
      slotKey: 'lunch',
      status: MealStatus.skipped,
    );
    final e1 =
        (await db.query(
              'tiffin_meal_entries',
              where: "period_id = 'p1'",
            )).single['id']
            as String;
    final e2 =
        (await db.query(
              'tiffin_meal_entries',
              where: "period_id = 'p2'",
            )).single['id']
            as String;
    for (final id in ['b1', 'b2']) {
      await db.insert('tiffin_bulk_operations', {
        'id': id,
        'provider_id': 'prov1',
        'start_date': '2025-06-01',
        'end_date': '2025-06-30',
        'scope_type': 'all',
        'affected_count': 1,
        'created_at': 0,
      });
    }
    Future<void> change(String bulk, String entry, String period) =>
        db.insert('tiffin_bulk_changes', {
          'bulk_id': bulk,
          'entry_id': entry,
          'period_id': period,
          'existed_before': 0,
          'revision_after': 1,
        });
    await change('b1', e1, 'p1');
    await change('b2', e1, 'p1');
    await change('b2', e2, 'p2');

    await repo.deletePeriod('p1');

    expect(await count('tiffin_periods', "id = 'p1'"), 0);
    expect(await count('tiffin_meal_entries', "period_id = 'p1'"), 0);
    expect(await count('tiffin_credit_ledger', "period_id = 'p1'"), 0);
    expect(await count('tiffin_bulk_changes', "period_id = 'p1'"), 0);
    // b1 had changes only in p1, so it goes. b2 still has its p2 change.
    expect(await count('tiffin_bulk_operations', "id = 'b1'"), 0);
    expect(await count('tiffin_bulk_operations', "id = 'b2'"), 1);
    expect(await count('tiffin_bulk_changes', "bulk_id = 'b2'"), 1);
    expect(await count('tiffin_meal_entries', "period_id = 'p2'"), 1);
  });

  test('deletePeriod of an empty period removes just that period', () async {
    expect(await repo.countEntriesInPeriod('p2'), 0);
    await repo.deletePeriod('p2');
    expect(await count('tiffin_periods'), 1);
    expect(await count('tiffin_credit_ledger', "period_id = 'p2'"), 0);
    expect(await count('tiffin_credit_ledger', "period_id = 'p1'"), 1);
  });
}
