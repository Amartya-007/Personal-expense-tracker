// Property 8: Period summary decomposition.
// glados re-exports package:test, so flutter_test is not imported here.
import 'package:glados/glados.dart';
import 'package:mykhata/domain/tiffin/ledger.dart';
import 'package:mykhata/domain/tiffin/tiffin_types.dart';

/// A ledger row whose amount sign follows its type (adjust may be either).
final _rowGen = any.combine2<LedgerType, int, LedgerRow>(
  any.choose(LedgerType.values),
  any.intInRange(0, 51),
  (type, n) {
    final amount = switch (type) {
      LedgerType.grant || LedgerType.carryIn || LedgerType.restore => n,
      LedgerType.consume || LedgerType.carryOut || LedgerType.expire => -n,
      LedgerType.adjust => n - 25,
    };
    return LedgerRow(periodId: 'p1', type: type, amount: amount, date: '2025-01-01');
  },
);

int _sum(Iterable<LedgerRow> rows, [bool Function(LedgerRow)? where]) =>
    rows.where(where ?? (_) => true).fold(0, (s, r) => s + r.amount);

void main() {
  // **Validates: Requirements 2.1, 2.3, 2.5**
  Glados(any.listWithLengthInRange(0, 40, _rowGen), ExploreConfig(numRuns: 100)).test(
    'Property 8: available equals the plain row sum and the displayed decomposition',
    (rows) {
      final s = PeriodSummary.from(totalsOf(rows), skipped: 0, pending: 0);
      int of(LedgerType t) => _sum(rows, (r) => r.type == t);

      // Plain sum of the rows.
      expect(s.available, _sum(rows));

      // allocation + carry-in - consumed - expired + adjustments, with consumed
      // net of restores. Carry-out rows also move the balance, so they are added.
      expect(s.allocation, of(LedgerType.grant));
      expect(s.carriedIn, of(LedgerType.carryIn));
      expect(s.adjustments, of(LedgerType.adjust));
      expect(s.consumed, -(of(LedgerType.consume) + of(LedgerType.restore)));
      expect(s.expired, -of(LedgerType.expire));
      expect(
        s.available,
        s.allocation + s.carriedIn - s.consumed - s.expired + s.adjustments + of(LedgerType.carryOut),
      );
    },
  );

  test('Property 8: empty ledger gives an all-zero summary', () {
    final s = PeriodSummary.from(totalsOf(const []), skipped: 0, pending: 0);
    expect([s.allocation, s.carriedIn, s.consumed, s.expired, s.adjustments, s.available],
        everyElement(0));
  });
}
