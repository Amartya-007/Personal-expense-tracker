// Feature: tiffin-tracker, Property 18: Period and policy validation
// **Validates: Requirements 8.10, 10.2, 10.3, 10.10, 12.2, 12.3**
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';
import 'package:mykhata/domain/tiffin/validators.dart';

import '../support/tiffin_test_support.dart';

void main() {
  Glados(any.intInRange(-50, 10050)).test('allocation accepted only in 0..9999', (
    v,
  ) {
    expect(validateAllocation(v) == null, v >= 0 && v <= 9999);
  });

  Glados(any.intInRange(-50, 10050)).test('capped policy accepts 1..9999', (v) {
    final err = validatePolicy(CreditPolicy(CreditPolicyType.carryCapped, v));
    expect(err == null, v >= 1 && v <= 9999);
  });

  Glados(any.intInRange(-50, 3700)).test('expiry policy accepts 1..3650', (v) {
    final err = validatePolicy(
      CreditPolicy(CreditPolicyType.expireAfterDays, v),
    );
    expect(err == null, v >= 1 && v <= 3650);
  });

  test('capped and expiry policies reject a missing value', () {
    expect(validatePolicy(const CreditPolicy(CreditPolicyType.carryCapped)), isNotNull);
    expect(validatePolicy(const CreditPolicy(CreditPolicyType.expireAfterDays)), isNotNull);
  });

  Glados(any.creditPolicy).test('generated policies are valid; value-free types always are', (
    p,
  ) {
    expect(validatePolicy(p), isNull);
    expect(validatePolicy(const CreditPolicy(CreditPolicyType.carryAll)), isNull);
    expect(validatePolicy(const CreditPolicy(CreditPolicyType.noCarry, 0)), isNull);
  });

  Glados(any.intInRange(0, 400)).test('reason accepted up to 200 characters', (n) {
    expect(validateReason('a' * n) == null, n <= 200);
  });

  test('reason null is valid; length is measured after trimming', () {
    expect(validateReason(null), isNull);
    expect(validateReason('  ${'a' * 200}  '), isNull);
    expect(validateReason('a' * 201), isNotNull);
  });

  Glados2(any.tiffinDate, any.intInRange(-400, 400)).test(
    'bulk range accepts end >= start and at most 366 days',
    (start, offset) {
      final end = addDays(start, offset);
      expect(
        validateBulkRange(start, end) == null,
        offset >= 0 && offset + 1 <= 366,
      );
    },
  );

  Glados2(any.tiffinDate, any.intInRange(1, 400)).test(
    'end before start is rejected by period and bulk validators',
    (start, back) {
      final end = addDays(start, -back);
      expect(validatePeriod(start, end, const []), isNotNull);
      expect(validateBulkRange(start, end), isNotNull);
    },
  );

  Glados3(any.tiffinDate, any.intInRange(0, 60), any.intInRange(0, 60)).test(
    'overlap is rejected with the conflicting range; touching-free ranges pass',
    (s, len1, len2) {
      final existing = Period(
        id: 'p1',
        start: s,
        end: addDays(s, len1),
        allocation: 10,
        policy: const CreditPolicy(CreditPolicyType.carryAll),
      );
      // Starts on the last day of the existing period: overlaps.
      final overlapEnd = addDays(existing.end, len2);
      final msg = validatePeriod(existing.end, overlapEnd, [existing]);
      expect(msg, isNotNull);
      expect(msg, contains(existing.start));
      expect(msg, contains(existing.end));
      // Editing the same period ignores itself.
      expect(
        validatePeriod(existing.start, existing.end, [existing], editingId: 'p1'),
        isNull,
      );
      // Starting the day after the end does not overlap.
      final next = addDays(existing.end, 1);
      expect(validatePeriod(next, addDays(next, len2), [existing]), isNull);
      // Ending the day before the start does not overlap.
      final prevEnd = addDays(existing.start, -1);
      expect(validatePeriod(addDays(prevEnd, -len2), prevEnd, [existing]), isNull);
    },
  );
}
