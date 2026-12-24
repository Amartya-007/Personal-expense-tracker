// Feature: tiffin-tracker, Property 9: Allocation edits append differences
// **Validates: Requirements 9.3, 9.4, 16.4**
import 'package:glados/glados.dart';
import 'package:mykhata/data/models/tiffin_models.dart';
import 'package:mykhata/data/repositories/tiffin_repository.dart'
    hide policyTypeName;
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

const _period = Period(
  id: 'per1',
  start: '2024-01-01',
  end: '2027-12-31',
  allocation: 50,
  policy: CreditPolicy(CreditPolicyType.carryAll),
);

Future<Map<String, Map<String, Object?>>> _ledgerById(dynamic db) async {
  final snap = await snapshotTables(db, ['tiffin_credit_ledger']);
  return {for (final r in snap['tiffin_credit_ledger']!) r['id']! as String: r};
}

Future<Map<String, int>> _statusCounts(dynamic db) async {
  final rows = await db.rawQuery(
    'SELECT status, COUNT(*) AS n FROM tiffin_meal_entries GROUP BY status',
  );
  return {for (final r in rows) r['status']! as String: r['n']! as int};
}

void main() {
  tearDownAll(closeTiffinTestDatabase);

  Glados2(
    any.listWithLengthInRange(1, 8, any.allocation),
    any.list(any.mealEntry),
  ).test('allocation edits append adjust rows and leave earlier rows and meal '
      'counts unchanged', (edits, rawEntries) async {
    final entries = {for (final e in rawEntries) e.id: e}.values.toList();

    final db = await openTiffinTestDatabase();
    await seedTiffin(db, periods: [_period]);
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
    final repo = TiffinRepository(now: TestClock().call);
    final countsBefore = await _statusCounts(db);

    for (final allocation in edits) {
      final before = await _ledgerById(db);
      await repo.updatePeriod('per1', allocation: allocation);
      final after = await _ledgerById(db);

      for (final e in before.entries) {
        expect(after[e.key], equals(e.value));
      }
      final sum = after.values
          .where((r) => r['entry_type'] == 'grant' || r['entry_type'] == 'adjust')
          .fold<int>(0, (s, r) => s + (r['amount']! as int));
      expect(sum, allocation);
      expect(await _statusCounts(db), equals(countsBefore));
    }
  });
}
