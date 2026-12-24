// Feature: tiffin-tracker, Property 11: Actual time rules (pure part)
// **Validates: Requirements 6.7, 7.3, 7.4, 7.5, 7.6**
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/ledger.dart';
import 'package:mykhata/domain/tiffin/month_view.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

/// kind 0 = status change, 1 = reason edit, 2 = time edit (Taken to Taken).
class _Op {
  const _Op(this.kind, this.status, this.minutes, this.clear);

  final int kind;
  final MealStatus status;
  final int minutes;
  final bool clear;

  @override
  String toString() => '_Op($kind, ${status.name}, $minutes, clear: $clear)';
}

extension on Any {
  Generator<List<_Op>> get ops => listWithLengthInRange(
    0,
    40,
    combine4<int, MealStatus, int, bool, _Op>(
      intInRange(0, 3),
      choose(MealStatus.values),
      dayMinutes,
      any.bool,
      _Op.new,
    ),
  );
}

void main() {
  const today = '2025-06-15';

  Glados(any.ops).test('actual time is set exactly while Taken and follows the edit rules', (
    ops,
  ) {
    var entry = const MealEntry(
      id: 'e1',
      providerId: 'prov1',
      periodId: 'per1',
      date: today,
      slotName: 'Lunch',
      slotKey: 'lunch',
      scheduledMinutes: 750,
      status: MealStatus.pending,
      statusChangedAt: 0,
      revision: 0,
    );
    var net = 0;
    var nowMs = 1;

    for (final op in ops) {
      final old = entry;
      final StatusRequest req;
      switch (op.kind) {
        case 0:
          req = StatusRequest(
            status: op.status,
            actualMinutes: op.minutes,
            clearRememberedTime: op.clear,
          );
        case 1:
          req = StatusRequest(
            status: old.status,
            replaceReason: true,
            reason: 'r${op.minutes}',
          );
        default:
          if (old.status != MealStatus.taken) continue;
          req = StatusRequest(status: MealStatus.taken, actualMinutes: op.minutes);
      }

      final t = transitionEntry(old, req, nowMs: nowMs++, today: today, netConsume: net);
      for (final r in t.rows) {
        net += r.amount;
      }
      entry = t.next;

      // Actual time is non-null exactly while Taken.
      expect(entry.actualMinutes != null, entry.status == MealStatus.taken);

      if (op.kind == 1) {
        // A reason edit never touches either time.
        expect(entry.actualMinutes, old.actualMinutes);
        expect(entry.rememberedActualMinutes, old.rememberedActualMinutes);
        expect(entry.reason, 'r${op.minutes}');
      }
      if (op.kind == 2) expect(entry.actualMinutes, op.minutes);

      if (op.kind == 0) {
        if (old.status == MealStatus.taken && op.status != MealStatus.taken) {
          // Leaving Taken keeps the old time unless clearing was confirmed.
          expect(entry.rememberedActualMinutes, op.clear ? null : old.actualMinutes);
        }
        if (old.status != MealStatus.taken && op.status == MealStatus.taken) {
          expect(entry.actualMinutes, op.minutes);
        }
      }
    }
  });

  Glados2(any.dayMinutes, any.dayMinutes).test('delta is actual minus scheduled; late when positive, early when negative', (
    actual,
    scheduled,
  ) {
    final e = MealEntry(
      id: 'e1',
      providerId: 'prov1',
      periodId: 'per1',
      date: today,
      slotName: 'Lunch',
      slotKey: 'lunch',
      scheduledMinutes: scheduled,
      status: MealStatus.taken,
      actualMinutes: actual,
      statusChangedAt: 0,
      revision: 1,
    );
    final d = actualDeltaMinutes(e)!;
    expect(d, actual - scheduled);
    expect(d > 0, actual > scheduled);
    expect(d < 0, actual < scheduled);
  });
}
