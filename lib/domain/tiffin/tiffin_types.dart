// Pure Dart domain types for the Tiffin tracker. No sqflite, Flutter or Riverpod imports.

enum MealStatus { pending, taken, skipped, cancelled }

enum LedgerType { grant, consume, restore, carryIn, carryOut, expire, adjust }

enum CreditPolicyType { carryAll, carryCapped, expireAfterDays, noCarry }

class CreditPolicy {
  const CreditPolicy(this.type, [this.value]);

  final CreditPolicyType type;

  /// Cap for [CreditPolicyType.carryCapped], days for [CreditPolicyType.expireAfterDays].
  final int? value;

  @override
  bool operator ==(Object other) =>
      other is CreditPolicy && other.type == type && other.value == value;

  @override
  int get hashCode => Object.hash(type, value);
}

class SlotDef {
  const SlotDef({
    required this.name,
    required this.key,
    required this.minutes,
    this.sortOrder = 0,
  });

  final String name;
  final String key;
  final int minutes;
  final int sortOrder;
}

class ScheduleVersion {
  const ScheduleVersion({
    required this.id,
    required this.effectiveFrom,
    required this.slotsByWeekday,
  });

  final String id;

  /// YYYY-MM-DD.
  final String effectiveFrom;

  /// Key 1 = Monday .. 7 = Sunday; enabled slots only.
  final Map<int, List<SlotDef>> slotsByWeekday;
}

class Period {
  const Period({
    required this.id,
    required this.start,
    required this.end,
    required this.allocation,
    required this.policy,
  });

  final String id;
  final String start;
  final String end;
  final int allocation;
  final CreditPolicy policy;
}

class MealEntry {
  const MealEntry({
    required this.id,
    required this.providerId,
    required this.periodId,
    required this.date,
    required this.slotName,
    required this.slotKey,
    required this.scheduledMinutes,
    required this.status,
    this.actualMinutes,
    this.rememberedActualMinutes,
    this.reason,
    required this.statusChangedAt,
    required this.revision,
  });

  final String id;
  final String providerId;
  final String periodId;
  final String date;
  final String slotName;
  final String slotKey;
  final int scheduledMinutes;
  final MealStatus status;
  final int? actualMinutes;
  final int? rememberedActualMinutes;
  final String? reason;
  final int statusChangedAt;
  final int revision;
}

class LedgerRow {
  const LedgerRow({
    required this.periodId,
    required this.type,
    required this.amount,
    this.entryId,
    required this.date,
  });

  final String periodId;
  final LedgerType type;
  final int amount;
  final String? entryId;
  final String date;
}
