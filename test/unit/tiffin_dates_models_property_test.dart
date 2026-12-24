// Feature: tiffin-tracker, Property 1: Date and model round trip
// **Validates: Requirements 13.5, 13.11**
// glados re-exports package:test, so flutter_test is not imported here.
import 'package:glados/glados.dart';
import 'package:mykhata/data/models/tiffin_models.dart';
import 'package:mykhata/domain/tiffin/tiffin_dates.dart';

import '../support/tiffin_test_support.dart';

/// Every row type built from one random draw, so each property run covers all.
class _Rows {
  _Rows(this.all);
  final List<Object> all;
  @override
  String toString() => 'Rows(${all.map((r) => (r as dynamic).toMap())})';
}

_Rows _buildRows(List<int> n, String date, String text) {
  String? maybe(int i, String v) => n[i].isEven ? null : v;
  int? maybeInt(int i) => n[i].isEven ? null : n[i];
  final slots = n[11].isEven ? null : [text, '${text}x', 'a,"b"'];
  return _Rows([
    TiffinProviderRow(
      id: text,
      name: text,
      policyType: 'carry_capped',
      policyValue: maybeInt(0),
      createdAt: n[1],
      updatedAt: n[2],
    ),
    TiffinPeriodRow(
      id: text,
      providerId: text,
      startDate: date,
      endDate: addDays(date, n[3] % 400),
      allocation: n[4] % 10000,
      policyType: 'expire_after_days',
      policyValue: maybeInt(5),
      createdAt: n[1],
      updatedAt: n[2],
    ),
    TiffinVersionRow(
      id: text,
      providerId: text,
      effectiveFrom: date,
      createdAt: n[1],
    ),
    TiffinSlotRow(
      id: text,
      versionId: text,
      weekday: 1 + n[6] % 7,
      name: text,
      slotKey: text,
      scheduledMinutes: n[7] % 1440,
      isEnabled: n[8].isEven,
      sortOrder: n[9] % 10,
    ),
    TiffinEntryRow(
      id: text,
      providerId: text,
      periodId: text,
      entryDate: date,
      slotName: text,
      slotKey: text,
      scheduledMinutes: n[7] % 1440,
      status: 'taken',
      actualMinutes: maybeInt(10),
      rememberedActualMinutes: maybeInt(9),
      reason: maybe(8, text),
      statusChangedAt: n[1],
      revision: 1 + n[0] % 50,
      createdAt: n[1],
      updatedAt: n[2],
    ),
    TiffinLedgerRow(
      id: text,
      providerId: text,
      periodId: text,
      entryId: maybe(3, text),
      entryType: 'consume',
      amount: n[4] % 3 - 1,
      ledgerDate: date,
      createdAt: n[1],
    ),
    TiffinBulkRow(
      id: text,
      providerId: text,
      startDate: date,
      endDate: addDays(date, n[3] % 60),
      scopeType: slots == null ? 'all' : 'slots',
      scopeSlotKeys: slots,
      reason: maybe(5, text),
      affectedCount: n[4],
      createdAt: n[1],
      undoneAt: maybeInt(2),
    ),
    TiffinBulkChangeRow(
      bulkId: text,
      entryId: text,
      periodId: text,
      existedBefore: n[8].isEven,
      prevStatus: maybe(6, 'taken'),
      prevActualMinutes: maybeInt(7),
      prevRememberedMinutes: maybeInt(9),
      prevReason: maybe(10, text),
      revisionAfter: 1 + n[0] % 50,
    ),
  ]);
}

/// Re-creates [row] through the fromMap of its own type.
Object _roundTrip(Object row) {
  final m = (row as dynamic).toMap() as Map<String, dynamic>;
  return switch (row) {
    TiffinProviderRow() => TiffinProviderRow.fromMap(m),
    TiffinPeriodRow() => TiffinPeriodRow.fromMap(m),
    TiffinVersionRow() => TiffinVersionRow.fromMap(m),
    TiffinSlotRow() => TiffinSlotRow.fromMap(m),
    TiffinEntryRow() => TiffinEntryRow.fromMap(m),
    TiffinLedgerRow() => TiffinLedgerRow.fromMap(m),
    TiffinBulkRow() => TiffinBulkRow.fromMap(m),
    TiffinBulkChangeRow() => TiffinBulkChangeRow.fromMap(m),
    _ => throw ArgumentError('unknown row $row'),
  };
}

void main() {
  final config = ExploreConfig(numRuns: 100);

  Glados<String>(any.tiffinDate, config).test(
    'isoDate(parseIsoDate(x)) == x and weekdayOf is 1-7',
    (x) {
      expect(isoDate(parseIsoDate(x)), x);
      expect(weekdayOf(x), inInclusiveRange(1, 7));
    },
  );

  Glados2<String, int>(any.tiffinDate, any.intInRange(-800, 800), config).test(
    'daysBetween and addDays agree',
    (x, n) {
      final y = addDays(x, n);
      expect(daysBetween(x, y), n);
      expect(daysBetween(y, x), -n);
      expect(addDays(y, -n), x);
      // One week forward keeps the weekday.
      expect(weekdayOf(addDays(x, 7)), weekdayOf(x));
    },
  );

  Glados<_Rows>(
    any.combine3<List<int>, String, String, _Rows>(
      any.listWithLength(12, any.intInRange(0, 1000000)),
      any.tiffinDate,
      any.lowercaseLetters,
      _buildRows,
    ),
    config,
  ).test('fromMap(toMap(row)) equals the row for every row model', (rows) {
    for (final row in rows.all) {
      final back = _roundTrip(row);
      expect(
        (back as dynamic).toMap(),
        equals((row as dynamic).toMap()),
        reason: '${row.runtimeType}',
      );
    }
  });
}
