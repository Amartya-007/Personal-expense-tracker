// Unit tests for entry uniqueness, upsert behaviour, atomic failure and
// negative balance in TiffinRepository.
// Validates: Requirements 6.10, 6.11, 13.9, 13.10, 17.9
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/tiffin_test_support.dart';

void main() {
  late Database db;
  late TiffinRepository repo;

  Future<int> count(String table, [String? where]) async =>
      Sqflite.firstIntValue(
        await db.rawQuery(
          'SELECT COUNT(*) FROM $table${where == null ? '' : ' WHERE $where'}',
        ),
      )!;

  Future<void> seed(int allocation) => seedTiffin(
    db,
    periods: [
      Period(
        id: 'p1',
        start: '2025-06-01',
        end: '2025-06-30',
        allocation: allocation,
        policy: const CreditPolicy(CreditPolicyType.carryAll),
      ),
    ],
    versions: [
      ScheduleVersion(
        id: 'v1',
        effectiveFrom: '2025-01-01',
        slotsByWeekday: {
          for (var d = 1; d <= 7; d++)
            d: const [
              SlotDef(name: 'Lunch', key: 'lunch', minutes: 720, sortOrder: 0),
            ],
        },
      ),
    ],
  );

  setUp(() async {
    db = await openTiffinTestDatabase();
    repo = TiffinRepository(now: TestClock().call);
  });

  tearDown(closeTiffinTestDatabase);

  test('a raw second entry for the same provider, date and slot throws', () async {
    await seed(10);
    await repo.setMealStatus(
      date: '2025-06-02',
      slotKey: 'lunch',
      status: MealStatus.skipped,
    );
    final row = Map<String, Object?>.of((await db.query('tiffin_meal_entries')).single)
      ..['id'] = 'duplicate';
    await expectLater(db.insert('tiffin_meal_entries', row), throwsA(isA<Exception>()));
    expect(await count('tiffin_meal_entries'), 1);
  });

  test('a status request on an existing meal updates it', () async {
    await seed(10);
    await repo.setMealStatus(
      date: '2025-06-02',
      slotKey: 'lunch',
      status: MealStatus.skipped,
    );
    final id = (await db.query('tiffin_meal_entries')).single['id'];
    await repo.setMealStatus(
      date: '2025-06-02',
      slotKey: 'lunch',
      status: MealStatus.taken,
      actualMinutes: 700,
    );
    final rows = await db.query('tiffin_meal_entries');
    expect(rows, hasLength(1));
    expect(rows.single['id'], id);
    expect(rows.single['status'], 'taken');
  });

  test('a failure after the first write leaves every tiffin table unchanged', () async {
    await seed(10);
    await repo.setMealStatus(
      date: '2025-06-02',
      slotKey: 'lunch',
      status: MealStatus.skipped,
    );
    final before = await snapshotTables(db, allTiffinTables);
    // The entry insert succeeds, then the consume ledger row aborts.
    await db.execute('''
      CREATE TRIGGER fail_consume BEFORE INSERT ON tiffin_credit_ledger
      WHEN NEW.entry_type = 'consume'
      BEGIN SELECT RAISE(ABORT, 'injected'); END
    ''');
    await expectLater(
      repo.setMealStatus(
        date: '2025-06-03',
        slotKey: 'lunch',
        status: MealStatus.taken,
        actualMinutes: 700,
      ),
      throwsA(anything),
    );
    expect(await snapshotTables(db, allTiffinTables), equals(before));
  });

  test('a negative balance still records Taken', () async {
    await seed(1);
    for (final date in ['2025-06-02', '2025-06-03']) {
      await repo.setMealStatus(
        date: date,
        slotKey: 'lunch',
        status: MealStatus.taken,
        actualMinutes: 700,
      );
    }
    expect(await count('tiffin_meal_entries', "status = 'taken'"), 2);
    final balance = Sqflite.firstIntValue(
      await db.rawQuery('SELECT SUM(amount) FROM tiffin_credit_ledger'),
    );
    expect(balance, -1);
  });
}
