import 'dart:math' as math;

import 'tiffin_dates.dart';
import 'tiffin_types.dart';

/// Credits that move into a period governed by [policyOfLaterPeriod].
int carryAmount(CreditPolicy policyOfLaterPeriod, int unused, int idleDays) {
  final u = math.max(0, unused);
  final v = policyOfLaterPeriod.value ?? 0;
  switch (policyOfLaterPeriod.type) {
    case CreditPolicyType.carryAll:
      return u;
    case CreditPolicyType.carryCapped:
      return math.min(u, v);
    case CreditPolicyType.noCarry:
      return 0;
    case CreditPolicyType.expireAfterDays:
      return idleDays <= v ? u : 0;
  }
}

/// A period as seen by [planCarry]. [baseCredits] is the sum of its ledger
/// rows excluding carry_in, carry_out and expire rows.
class PeriodFacts {
  const PeriodFacts({
    required this.id,
    required this.start,
    required this.end,
    required this.policy,
    required this.baseCredits,
  });

  final String id;
  final String start;
  final String end;
  final CreditPolicy policy;
  final int baseCredits;
}

/// Target carry-in and expire totals by period id.
class CarryPlan {
  const CarryPlan({required this.carryIn, required this.expire});

  final Map<String, int> carryIn;
  final Map<String, int> expire;
}

CarryPlan planCarry(List<PeriodFacts> periodsSortedByStart, String today) {
  final carryIn = <String, int>{};
  final expire = <String, int>{};
  final ps = periodsSortedByStart;
  var incoming = 0;
  for (var k = 0; k < ps.length; k++) {
    final p = ps[k];
    carryIn[p.id] = incoming;
    final avail = math.max(0, p.baseCredits + incoming);
    final hasNext = k + 1 < ps.length;
    var carryOut = 0;
    var governing = p.policy;
    if (hasNext) {
      final next = ps[k + 1];
      final idle = math.max(0, daysBetween(p.end, next.start) - 1);
      carryOut = carryAmount(next.policy, avail, idle);
      governing = next.policy;
    }
    final expires = governing.type == CreditPolicyType.expireAfterDays &&
        daysBetween(addDays(p.end, governing.value ?? 0), today) > 0;
    expire[p.id] = expires ? avail - carryOut : 0;
    incoming = carryOut;
  }
  return CarryPlan(carryIn: carryIn, expire: expire);
}
