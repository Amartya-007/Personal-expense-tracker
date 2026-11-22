// Feature: tiffin-tracker, Property 11: Actual time rules (repository part)
// **Validates: Requirements 6.7, 7.4, 7.6, 7.7, 7.8**
// Feature: tiffin-tracker, Property 12: Taken date rule
// **Validates: Requirements 6.7, 7.4, 7.6, 7.7, 7.8**
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

const _period = Period(
  id: 'per1',
  start: '2025-01-01',
  end: '2025-12-31',
  allocation: 3,
  policy: CreditPolicy(CreditPolicyType.carryAll),
);

final _version = ScheduleVersion(
  id: 'v0',
  effectiveFrom: '2024-01-01',
  slotsByWeekday: {
    for (var d = 1; d <= 7; d++)
      d: [
        for (var i = 0; i < defaultSlotKeys.length; i++)
          SlotDef(
            name: defaultSlotKeys[i],
            key: defaultSlotKeys[i],
            minutes: 480 + i * 240,
            sortOrder: i,
          ),
      ],
  },
);

const _tables = ['tiffin_meal_entries', 'tiffin_credit_ledger'];

String _date(int dayOfYear) {
  final d = DateTime.utc(2025, 1, 1).add(Duration(days: dayOfYear));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

void main() {
  tearDownAll(closeTiffinTestDatabase);

  // Each int encodes one operation: kind (5), minutes (1440), clear flag (2).
  Glados(any.list(any.intInRange(0, 14400))).test(
    'actual_minutes is set exactly while Taken; remembered time follows the clear flag',
    (ops) async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period], versions: [_version]);
      final repo = TiffinRepository(now: TestClock().call);
      const date = '2025-06-10';

      Future<Map<String, Object?>?> row() async {
        final r = await db.query('tiffin_meal_entries');
        return r.isEmpty ? null : r.first;
      }

      for (final n in ops) {
        final kind = n % 5;
        final minutes = (n ~/ 5) % 1440;
        final clear = (n ~/ 7200).isOdd;
        final before = await row();
        final beforeStatus = before?['status'];
        final beforeActual = before?['actual_minutes'];
        final beforeRemembered = before?['remembered_actual_minutes'];

        if (kind <= 2) {
          final status = [
            MealStatus.taken,
            MealStatus.skipped,
            MealStatus.cancelled,
          ][kind];
          await repo.setMealStatus(
            date: date,
            slotKey: 'lunch',
            status: status,
            actualMinutes: status == MealStatus.taken ? minutes : null,
            clearRememberedTime: clear,
          );
        } else if (before == null) {
          continue;
        } else if (kind == 3) {
          await repo.setReason(
            entryId: before['id']! as String,
            reason: n.isEven ? 'reason $n' : null,
          );
        } else {
          if (beforeStatus != 'taken') continue;
          await repo.setActualTime(
            entryId: before['id']! as String,
            minutes: minutes,
          );
        }

        final after = (await row())!;
        final status = after['status'];
        expect(after['actual_minutes'] != null, status == 'taken');

        if (kind == 3) {
          expect(after['actual_minutes'], beforeActual);
          expect(after['remembered_actual_minutes'], beforeRemembered);
        } else if (kind == 4) {
          expect(after['actual_minutes'], minutes);
        } else if (kind == 0) {
          expect(after['actual_minutes'], minutes);
          if (beforeStatus != 'taken') {
            expect(after['remembered_actual_minutes'], isNull);
          }
        } else if (beforeStatus == 'taken') {
          expect(
            after['remembered_actual_minutes'],
            clear ? null : beforeActual,
          );
        } else {
          expect(after['remembered_actual_minutes'], beforeRemembered);
        }
      }
    },
  );

  // Clock is 2025-06-15 (day 165 of the period).
  Glados2(any.intInRange(0, 365), any.bool).test(
    'Taken succeeds only for today or earlier; future dates change nothing',
    (day, withTime) async {
      final db = await openTiffinTestDatabase();
      await seedTiffin(db, periods: [_period], versions: [_version]);
      final repo = TiffinRepository(now: TestClock().call);
      final date = _date(day);
      const today = '2025-06-15';
      final before = await snapshotTables(db, _tables);

      Object? error;
      try {
        await repo.setMealStatus(
          date: date,
          slotKey: 'lunch',
          status: MealStatus.taken,
          actualMinutes: withTime ? 600 : null,
        );
      } on TiffinException catch (e) {
        error = e;
      }

      final shouldSucceed =
          date.compareTo(today) < 0 ? withTime : date == today;
      if (shouldSucceed) {
        expect(error, isNull);
        final rows = await db.query('tiffin_meal_entries');
        expect(rows.length, 1);
        expect(rows.first['status'], 'taken');
        expect(rows.first['actual_minutes'], withTime ? 600 : 12 * 60 + 30);
      } else {
        expect(error, isA<TiffinException>());
        expect(await snapshotTables(db, _tables), equals(before));
      }
    },
  );
}
