// Feature: tiffin-tracker, Property 16: Carry amount per policy
// **Validates: Requirements 10.4, 10.5, 10.6, 10.7, 10.8**
import 'dart:math' as math;

import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/carry_policy.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

import '../support/tiffin_test_support.dart';

/// One generated link of a period chain: idle days before it, its length in
/// days, its policy and its base credits.
class _Link {
  const _Link(this.gap, this.len, this.policy, this.base);

  final int gap;
  final int len;
  final CreditPolicy policy;
  final int base;

  @override
  String toString() => '_Link(gap $gap, len $len, ${policy.type.name} '
      '${policy.value}, base $base)';
}

void main() {
  Glados3(any.creditPolicy, any.intInRange(-100, 10100), any.intInRange(0, 4000))
      .test('carryAmount matches the rule of each policy', (policy, unused, idle) {
    final u = math.max(0, unused);
    final c = carryAmount(policy, unused, idle);
    final v = policy.value ?? 0;
    expect(c, lessThanOrEqualTo(u));
    expect(c, greaterThanOrEqualTo(0));
    switch (policy.type) {
      case CreditPolicyType.carryAll:
        expect(c, u);
      case CreditPolicyType.carryCapped:
        expect(c, math.min(u, v));
      case CreditPolicyType.noCarry:
        expect(c, 0);
      case CreditPolicyType.expireAfterDays:
        expect(c, idle <= v ? u : 0);
    }
  });

  final link = any.combine4<int, int, CreditPolicy, int, _Link>(
    any.intInRange(0, 40),
    any.intInRange(1, 40),
    any.creditPolicy,
    any.intInRange(-20, 500),
    _Link.new,
  );

  Glados(any.listWithLengthInRange(1, 7, link)).test(
    'in a period chain carry-in sums equal carry-out sums',
    (links) {
      final periods = <PeriodFacts>[];
      var prevEnd = '2024-12-31';
      for (var i = 0; i < links.length; i++) {
        final l = links[i];
        final start = addDays(prevEnd, 1 + l.gap);
        final end = addDays(start, l.len - 1);
        periods.add(PeriodFacts(
          id: 'p$i',
          start: start,
          end: end,
          policy: l.policy,
          baseCredits: l.base,
        ));
        prevEnd = end;
      }

      final plan = planCarry(periods, '2025-01-01');

      // Carry-out of period k is recomputed from the policy of period k+1;
      // the last period carries out nothing.
      var sumIn = 0;
      var sumOut = 0;
      for (var k = 0; k < periods.length; k++) {
        final p = periods[k];
        final carryIn = plan.carryIn[p.id]!;
        sumIn += carryIn;
        var carryOut = 0;
        if (k + 1 < periods.length) {
          final next = periods[k + 1];
          final avail = math.max(0, p.baseCredits + carryIn);
          final idle = daysBetween(p.end, next.start) - 1;
          carryOut = carryAmount(next.policy, avail, idle);
          expect(carryOut, lessThanOrEqualTo(avail));
          expect(plan.carryIn[next.id], carryOut);
        }
        sumOut -= carryOut;
      }
      expect(plan.carryIn[periods.first.id], 0);
      expect(sumIn, -sumOut);
    },
  );
}
