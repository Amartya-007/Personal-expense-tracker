import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/domain/tiffin/carry_policy.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

PeriodFacts period(String id, String start, String end, CreditPolicy policy,
        int base) =>
    PeriodFacts(
        id: id, start: start, end: end, policy: policy, baseCredits: base);

const all = CreditPolicy(CreditPolicyType.carryAll);
const none = CreditPolicy(CreditPolicyType.noCarry);
CreditPolicy capped(int n) => CreditPolicy(CreditPolicyType.carryCapped, n);
CreditPolicy expire(int n) => CreditPolicy(CreditPolicyType.expireAfterDays, n);

void main() {
  group('carryAmount', () {
    test('carryAll carries everything, negatives clamp to 0', () {
      expect(carryAmount(all, 7, 100), 7);
      expect(carryAmount(all, -3, 0), 0);
    });

    test('noCarry carries nothing', () {
      expect(carryAmount(none, 7, 0), 0);
    });

    test('carryCapped: cap below, equal to and above unused', () {
      expect(carryAmount(capped(4), 7, 0), 4);
      expect(carryAmount(capped(7), 7, 0), 7);
      expect(carryAmount(capped(9), 7, 0), 7);
    });

    test('expireAfterDays: idle days N carries, N+1 does not', () {
      expect(carryAmount(expire(5), 7, 5), 7);
      expect(carryAmount(expire(5), 7, 6), 0);
    });
  });

  group('planCarry', () {
    test('chain of three carryAll periods accumulates', () {
      final plan = planCarry([
        period('a', '2025-01-01', '2025-01-31', all, 10),
        period('b', '2025-02-01', '2025-02-28', all, 5),
        period('c', '2025-03-01', '2025-03-31', all, 0),
      ], '2025-03-15');
      expect(plan.carryIn, {'a': 0, 'b': 10, 'c': 15});
      expect(plan.expire, {'a': 0, 'b': 0, 'c': 0});
    });

    test('chain of three carryCapped periods caps each hop', () {
      final plan = planCarry([
        period('a', '2025-01-01', '2025-01-31', capped(4), 10),
        period('b', '2025-02-01', '2025-02-28', capped(4), 5),
        period('c', '2025-03-01', '2025-03-31', capped(4), 0),
      ], '2025-03-15');
      expect(plan.carryIn, {'a': 0, 'b': 4, 'c': 4});
    });

    test('chain of three with noCarry in the middle breaks the chain', () {
      final plan = planCarry([
        period('a', '2025-01-01', '2025-01-31', all, 10),
        period('b', '2025-02-01', '2025-02-28', none, 5),
        period('c', '2025-03-01', '2025-03-31', all, 0),
      ], '2025-03-15');
      expect(plan.carryIn, {'a': 0, 'b': 0, 'c': 5});
    });

    test('expireAfterDays at idle N carries and records no expiry', () {
      // end 01-31, next starts 02-06: idle = 5.
      final plan = planCarry([
        period('a', '2025-01-01', '2025-01-31', all, 10),
        period('b', '2025-02-06', '2025-02-28', expire(5), 0),
      ], '2025-03-01');
      expect(plan.carryIn['b'], 10);
      expect(plan.expire['a'], 0);
    });

    test('expireAfterDays at idle N+1 drops credits and records expiry', () {
      // next starts 02-07: idle = 6.
      final plan = planCarry([
        period('a', '2025-01-01', '2025-01-31', all, 10),
        period('b', '2025-02-07', '2025-02-28', expire(5), 0),
      ], '2025-03-01');
      expect(plan.carryIn['b'], 0);
      expect(plan.expire['a'], 10);
    });

    test('expiry is recorded only after end + N days has passed', () {
      final ps = [
        period('a', '2025-01-01', '2025-01-31', all, 10),
        period('b', '2025-02-07', '2025-02-28', expire(5), 0),
      ];
      final expiryDay = addDays('2025-01-31', 5); // 2025-02-05
      expect(planCarry(ps, expiryDay).expire['a'], 0);
      expect(planCarry(ps, addDays(expiryDay, 1)).expire['a'], 10);
    });

    test('last period with expireAfterDays expires its own credits', () {
      final ps = [period('a', '2025-01-01', '2025-01-31', expire(5), 10)];
      expect(planCarry(ps, '2025-02-05').expire['a'], 0);
      expect(planCarry(ps, '2025-02-06').expire['a'], 10);
    });

    test('planCarry is idempotent', () {
      final ps = [
        period('a', '2025-01-01', '2025-01-31', all, 10),
        period('b', '2025-02-07', '2025-02-28', expire(5), 3),
        period('c', '2025-03-01', '2025-03-31', capped(2), 0),
      ];
      final first = planCarry(ps, '2025-04-01');
      final second = planCarry(ps, '2025-04-01');
      expect(second.carryIn, first.carryIn);
      expect(second.expire, first.expire);
    });
  });
}
