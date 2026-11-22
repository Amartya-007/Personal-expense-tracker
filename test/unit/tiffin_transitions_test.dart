import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/domain/tiffin/ledger.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

MealEntry entry(MealStatus s, {int? actual, int? remembered, String? reason}) => MealEntry(
      id: 'e1',
      providerId: 'p1',
      periodId: 'per1',
      date: '2025-01-10',
      slotName: 'Lunch',
      slotKey: 'lunch',
      scheduledMinutes: 720,
      status: s,
      actualMinutes: s == MealStatus.taken ? (actual ?? 730) : null,
      rememberedActualMinutes: remembered,
      reason: reason,
      statusChangedAt: 1,
      revision: 1,
    );

// A consistent ledger has net consume -1 exactly when the entry is Taken.
Transition run(MealEntry old, StatusRequest req) => transitionEntry(
      old,
      req,
      nowMs: 100,
      today: '2025-01-10',
      netConsume: old.status == MealStatus.taken ? -1 : 0,
    );

int balance(List<LedgerRow> rows) => rows.fold(0, (a, r) => a + r.amount);

void main() {
  const all = MealStatus.values;

  for (final from in all) {
    for (final to in all) {
      test('${from.name} -> ${to.name}', () {
        final t = run(entry(from), StatusRequest(status: to, actualMinutes: 740));
        expect(t.next.status, to);
        if (from == MealStatus.taken && to == MealStatus.taken) {
          expect(t.rows, isEmpty);
        } else if (to == MealStatus.taken) {
          expect(t.rows.map((r) => r.type), [LedgerType.consume]);
          expect(balance(t.rows), -1);
        } else if (from == MealStatus.taken) {
          expect(t.rows.map((r) => r.type), [LedgerType.restore]);
          expect(balance(t.rows), 1);
        } else {
          expect(t.rows, isEmpty);
          expect(balance(t.rows), 0);
        }
      });
    }
  }

  test('leaving Taken remembers the actual time, or clears it when confirmed', () {
    final kept = run(entry(MealStatus.taken, actual: 735), const StatusRequest(status: MealStatus.skipped));
    expect(kept.next.actualMinutes, isNull);
    expect(kept.next.rememberedActualMinutes, 735);
    final cleared = run(entry(MealStatus.taken, actual: 735),
        const StatusRequest(status: MealStatus.skipped, clearRememberedTime: true));
    expect(cleared.next.rememberedActualMinutes, isNull);
  });

  test('reason edit on Taken preserves actual time and emits no rows', () {
    final t = run(
      entry(MealStatus.taken, actual: 735),
      const StatusRequest(status: MealStatus.taken, reason: 'late', replaceReason: true),
    );
    expect(t.next.actualMinutes, 735);
    expect(t.next.reason, 'late');
    expect(t.rows, isEmpty);
    expect(t.next.statusChangedAt, 1);
  });

  test('becoming Taken without a time throws', () {
    expect(() => run(entry(MealStatus.pending), const StatusRequest(status: MealStatus.taken)),
        throwsArgumentError);
  });
}
