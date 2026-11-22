// Pure ledger rules for the Tiffin tracker: entry transitions and period totals.

import 'tiffin_types.dart';

/// A request to set a meal's status. Slot and period fields are used only
/// when no entry exists yet and one must be created.
class StatusRequest {
  const StatusRequest({
    required this.status,
    this.actualMinutes,
    this.reason,
    this.replaceReason = false,
    this.clearRememberedTime = false,
    this.newId,
    this.providerId,
    this.periodId,
    this.date,
    this.slotName,
    this.slotKey,
    this.scheduledMinutes,
  });

  final MealStatus status;

  /// Time for a transition into Taken, or a new time for Taken to Taken.
  final int? actualMinutes;
  final String? reason;

  /// When false the old reason is kept; when true [reason] replaces it (null clears).
  final bool replaceReason;

  /// The user confirmed clearing the recorded time when leaving Taken.
  final bool clearRememberedTime;

  // Needed only when creating an entry.
  final String? newId;
  final String? providerId;
  final String? periodId;
  final String? date;
  final String? slotName;
  final String? slotKey;
  final int? scheduledMinutes;
}

class Transition {
  const Transition(this.next, this.rows);

  final MealEntry next;
  final List<LedgerRow> rows;
}

/// Applies [req] to [old] (null creates a Pending entry first) per the design's
/// transition table. [netConsume] is the entry's SUM of consume and restore rows
/// (0 or -1); rows are emitted only when it keeps that sum within 0 and -1.
Transition transitionEntry(
  MealEntry? old,
  StatusRequest req, {
  required int nowMs,
  required String today,
  required int netConsume,
}) {
  final base = old ??
      MealEntry(
        id: req.newId!,
        providerId: req.providerId!,
        periodId: req.periodId!,
        date: req.date!,
        slotName: req.slotName!,
        slotKey: req.slotKey!,
        scheduledMinutes: req.scheduledMinutes!,
        status: MealStatus.pending,
        statusChangedAt: nowMs,
        revision: 0,
      );

  final from = base.status;
  final to = req.status;
  final wasTaken = from == MealStatus.taken;
  final becomesTaken = to == MealStatus.taken;

  int? actual;
  int? remembered = base.rememberedActualMinutes;
  if (becomesTaken) {
    actual = wasTaken ? (req.actualMinutes ?? base.actualMinutes) : req.actualMinutes;
    if (actual == null) {
      throw ArgumentError('actualMinutes is required when a meal becomes Taken');
    }
    if (!wasTaken) remembered = null;
  } else if (wasTaken) {
    actual = null;
    remembered = req.clearRememberedTime ? null : base.actualMinutes;
  }

  final rows = <LedgerRow>[];
  LedgerRow row(LedgerType t, int amount) => LedgerRow(
        periodId: base.periodId,
        type: t,
        amount: amount,
        entryId: base.id,
        date: today,
      );
  if (becomesTaken && netConsume == 0) {
    rows.add(row(LedgerType.consume, -1));
  } else if (!becomesTaken && netConsume == -1) {
    rows.add(row(LedgerType.restore, 1));
  }

  final next = MealEntry(
    id: base.id,
    providerId: base.providerId,
    periodId: base.periodId,
    date: base.date,
    slotName: base.slotName,
    slotKey: base.slotKey,
    scheduledMinutes: base.scheduledMinutes,
    status: to,
    actualMinutes: actual,
    rememberedActualMinutes: remembered,
    reason: req.replaceReason ? req.reason : base.reason,
    statusChangedAt: (old == null || from != to) ? nowMs : base.statusChangedAt,
    revision: base.revision + 1,
  );
  return Transition(next, rows);
}

/// Ledger sums for one period. Amounts keep their stored sign, so [consumed],
/// [carryOut] and [expired] are normally zero or negative.
class PeriodTotals {
  const PeriodTotals({
    this.allocationGrants = 0,
    this.adjustments = 0,
    this.carryIn = 0,
    this.carryOut = 0,
    this.expired = 0,
    this.consumed = 0,
    this.restored = 0,
  });

  final int allocationGrants, adjustments, carryIn, carryOut, expired, consumed, restored;

  int get balance =>
      allocationGrants + adjustments + carryIn + carryOut + expired + consumed + restored;
}

PeriodTotals totalsOf(Iterable<LedgerRow> rows) {
  var grant = 0, adjust = 0, cIn = 0, cOut = 0, exp = 0, cons = 0, rest = 0;
  for (final r in rows) {
    switch (r.type) {
      case LedgerType.grant:
        grant += r.amount;
      case LedgerType.adjust:
        adjust += r.amount;
      case LedgerType.carryIn:
        cIn += r.amount;
      case LedgerType.carryOut:
        cOut += r.amount;
      case LedgerType.expire:
        exp += r.amount;
      case LedgerType.consume:
        cons += r.amount;
      case LedgerType.restore:
        rest += r.amount;
    }
  }
  return PeriodTotals(
    allocationGrants: grant,
    adjustments: adjust,
    carryIn: cIn,
    carryOut: cOut,
    expired: exp,
    consumed: cons,
    restored: rest,
  );
}

/// Display summary for a period: [consumed] is the Taken count (positive),
/// [expired] the expired credits (positive), [available] the ledger balance.
class PeriodSummary {
  const PeriodSummary({
    required this.allocation,
    required this.carriedIn,
    required this.consumed,
    required this.skipped,
    required this.pending,
    required this.expired,
    required this.adjustments,
    required this.available,
  });

  factory PeriodSummary.from(PeriodTotals t, {required int skipped, required int pending}) =>
      PeriodSummary(
        allocation: t.allocationGrants,
        carriedIn: t.carryIn,
        consumed: -(t.consumed + t.restored),
        skipped: skipped,
        pending: pending,
        expired: -t.expired,
        adjustments: t.adjustments,
        available: t.balance,
      );

  final int allocation, carriedIn, consumed, skipped, pending, expired, adjustments, available;
}
