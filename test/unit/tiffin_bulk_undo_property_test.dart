// Feature: tiffin-tracker, Property 15: Bulk skip undo
// **Validates: Requirements 8.12, 8.13, 16.5**
import 'package:glados/glados.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/bulk_skip_planner.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;

import '../support/tiffin_test_support.dart';

const _period = Period(
  id: 'per1',
  start: '2025-01-01',
  end: '2025-12-31',
  allocation: 5,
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

/// Stored entries keyed by date|slot, without revision and timestamps.
Future<Map<String, Map<String, Object?>>> _entries(dynamic db) async {
  final rows = await db.rawQuery(
    'SELECT entry_date, slot_key, status, actual_minutes, '
    'remembered_actual_minutes, reason FROM tiffin_meal_entries',
  );
  return {
    for (final r in rows)
      '${r['entry_date']}|${r['slot_key']}': Map<String, Object?>.of(r),
  };
}

Future<int> _balance(dynamic db) async {
  final rows = await db.rawQuery(
    'SELECT COALESCE(SUM(amount), 0) AS s FROM tiffin_credit_ledger '
    'WHERE period_id = ?',
    [_period.id],
  );
  return Sqflite.firstIntValue(rows)!;
}

/// Packed parameters: start offset 0..100, end 0..20 days after start, scope bit.
({String start, String end, BulkScope scope}) _range(int p) {
  final start = addDays('2025-01-01', p % 101);
  final len = (p ~/ 101) % 21;
  final all = (p ~/ (101 * 21)).isEven;
  return (
    start: start,
    end: addDays(start, len),
    scope: all
        ? const BulkScope(type: BulkScopeType.all)
        : const BulkScope(type: BulkScopeType.slots, slotKeys: {'lunch'}),
  );
}

const _packedMax = 101 * 21 * 2;

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Future<TiffinRepository> setUpRepo(
    dynamic db,
    List<MealAction> actions,
  ) async {
    await seedTiffin(db, periods: [_period], versions: [_version]);
    final repo = TiffinRepository(now: TestClock().call);
    for (final a in actions) {
      await repo.setMealStatus(
        date: a.date,
        slotKey: a.slotKey,
        status: a.status,
        actualMinutes: a.status == MealStatus.taken ? (a.minutes ?? 600) : null,
      );
    }
    return repo;
  }

  Glados3(
    any.mealActions(),
    any.intInRange(0, _packedMax),
    any.bool,
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'undo with no edits restores entries and balance',
    (actions, packed, overwrite) async {
      final db = await openTiffinTestDatabase();
      final repo = await setUpRepo(db, actions);
      final r = _range(packed);
      final entriesBefore = await _entries(db);
      final balanceBefore = await _balance(db);

      final plan = await repo.previewBulkSkip(
        start: r.start,
        end: r.end,
        scope: r.scope,
      );
      final id = await repo.applyBulkSkip(
        plan: plan,
        overwriteTaken: overwrite,
        start: r.start,
        end: r.end,
        scope: r.scope,
        reason: 'trip',
      );
      final result = await repo.undoBulk(id);

      expect(result.leftUnchanged, 0);
      expect(await _entries(db), equals(entriesBefore));
      expect(await _balance(db), balanceBefore);
    },
  );

  Glados3(
    any.mealActions(),
    any.intInRange(0, _packedMax),
    any.intInRange(1, 1 << 12),
    ExploreConfig(numRuns: 30),
  ).test(
    timeout: const Timeout(Duration(minutes: 10)),
    'undo leaves edited entries and restores the rest',
    (actions, packed, mask) async {
      final db = await openTiffinTestDatabase();
      final repo = await setUpRepo(db, actions);
      final r = _range(packed);
      final entriesBefore = await _entries(db);

      final plan = await repo.previewBulkSkip(
        start: r.start,
        end: r.end,
        scope: r.scope,
      );
      final id = await repo.applyBulkSkip(
        plan: plan,
        overwriteTaken: true,
        start: r.start,
        end: r.end,
        scope: r.scope,
      );

      // Edit a subset of the affected entries; each edit bumps the revision.
      final affected = await db.rawQuery(
        'SELECT e.entry_date, e.slot_key FROM tiffin_bulk_changes c '
        'JOIN tiffin_meal_entries e ON e.id = c.entry_id '
        'WHERE c.bulk_id = ? ORDER BY e.entry_date, e.slot_key',
        [id],
      );
      final edited = <String>{};
      for (var i = 0; i < affected.length; i++) {
        if ((mask >> (i % 12)) & 1 == 0) continue;
        final date = affected[i]['entry_date']! as String;
        final slot = affected[i]['slot_key']! as String;
        await repo.setMealStatus(
          date: date,
          slotKey: slot,
          status: MealStatus.taken,
          actualMinutes: 600,
        );
        edited.add('$date|$slot');
      }
      final entriesEdited = await _entries(db);

      final result = await repo.undoBulk(id);
      final entriesAfter = await _entries(db);

      expect(result.leftUnchanged, edited.length);
      expect(result.restored, affected.length - edited.length);
      for (final k in {...entriesBefore.keys, ...entriesEdited.keys}) {
        final expected = edited.contains(k)
            ? entriesEdited[k]
            : entriesBefore[k];
        expect(entriesAfter[k], expected, reason: k);
      }
    },
  );
}
