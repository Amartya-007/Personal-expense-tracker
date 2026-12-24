import 'dart:convert';

// Row models mirror the tiffin_* tables. Dates are ISO 'yyyy-MM-dd' strings,
// timestamps are epoch milliseconds, booleans are 0/1 in the map.

int _i(Object? v) => (v as num).toInt();
int? _iN(Object? v) => v == null ? null : (v as num).toInt();

class TiffinProviderRow {
  final String id;
  final String name;
  final String policyType;
  final int? policyValue;
  final int createdAt;
  final int updatedAt;

  const TiffinProviderRow({
    required this.id,
    required this.name,
    this.policyType = 'carry_all',
    this.policyValue,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'policy_type': policyType,
        'policy_value': policyValue,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory TiffinProviderRow.fromMap(Map<String, dynamic> m) =>
      TiffinProviderRow(
        id: m['id'] as String,
        name: m['name'] as String,
        policyType: m['policy_type'] as String,
        policyValue: _iN(m['policy_value']),
        createdAt: _i(m['created_at']),
        updatedAt: _i(m['updated_at']),
      );
}

class TiffinPeriodRow {
  final String id;
  final String providerId;
  final String startDate;
  final String endDate;
  final int allocation;
  final String policyType;
  final int? policyValue;
  final int createdAt;
  final int updatedAt;

  const TiffinPeriodRow({
    required this.id,
    required this.providerId,
    required this.startDate,
    required this.endDate,
    required this.allocation,
    required this.policyType,
    this.policyValue,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'provider_id': providerId,
        'start_date': startDate,
        'end_date': endDate,
        'allocation': allocation,
        'policy_type': policyType,
        'policy_value': policyValue,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory TiffinPeriodRow.fromMap(Map<String, dynamic> m) => TiffinPeriodRow(
        id: m['id'] as String,
        providerId: m['provider_id'] as String,
        startDate: m['start_date'] as String,
        endDate: m['end_date'] as String,
        allocation: _i(m['allocation']),
        policyType: m['policy_type'] as String,
        policyValue: _iN(m['policy_value']),
        createdAt: _i(m['created_at']),
        updatedAt: _i(m['updated_at']),
      );
}

class TiffinVersionRow {
  final String id;
  final String providerId;
  final String effectiveFrom;
  final int createdAt;

  const TiffinVersionRow({
    required this.id,
    required this.providerId,
    required this.effectiveFrom,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'provider_id': providerId,
        'effective_from': effectiveFrom,
        'created_at': createdAt,
      };

  factory TiffinVersionRow.fromMap(Map<String, dynamic> m) => TiffinVersionRow(
        id: m['id'] as String,
        providerId: m['provider_id'] as String,
        effectiveFrom: m['effective_from'] as String,
        createdAt: _i(m['created_at']),
      );
}

class TiffinSlotRow {
  final String id;
  final String versionId;
  final int weekday;
  final String name;
  final String slotKey;
  final int scheduledMinutes;
  final bool isEnabled;
  final int sortOrder;

  const TiffinSlotRow({
    required this.id,
    required this.versionId,
    required this.weekday,
    required this.name,
    required this.slotKey,
    required this.scheduledMinutes,
    this.isEnabled = true,
    this.sortOrder = 0,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'version_id': versionId,
        'weekday': weekday,
        'name': name,
        'slot_key': slotKey,
        'scheduled_minutes': scheduledMinutes,
        'is_enabled': isEnabled ? 1 : 0,
        'sort_order': sortOrder,
      };

  factory TiffinSlotRow.fromMap(Map<String, dynamic> m) => TiffinSlotRow(
        id: m['id'] as String,
        versionId: m['version_id'] as String,
        weekday: _i(m['weekday']),
        name: m['name'] as String,
        slotKey: m['slot_key'] as String,
        scheduledMinutes: _i(m['scheduled_minutes']),
        isEnabled: (_iN(m['is_enabled']) ?? 1) == 1,
        sortOrder: _iN(m['sort_order']) ?? 0,
      );
}

class TiffinEntryRow {
  final String id;
  final String providerId;
  final String periodId;
  final String entryDate;
  final String slotName;
  final String slotKey;
  final int scheduledMinutes;
  final String status;
  final int? actualMinutes;
  final int? rememberedActualMinutes;
  final String? reason;
  final int statusChangedAt;
  final int revision;
  final int createdAt;
  final int updatedAt;

  const TiffinEntryRow({
    required this.id,
    required this.providerId,
    required this.periodId,
    required this.entryDate,
    required this.slotName,
    required this.slotKey,
    required this.scheduledMinutes,
    this.status = 'pending',
    this.actualMinutes,
    this.rememberedActualMinutes,
    this.reason,
    required this.statusChangedAt,
    this.revision = 1,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'provider_id': providerId,
        'period_id': periodId,
        'entry_date': entryDate,
        'slot_name': slotName,
        'slot_key': slotKey,
        'scheduled_minutes': scheduledMinutes,
        'status': status,
        'actual_minutes': actualMinutes,
        'remembered_actual_minutes': rememberedActualMinutes,
        'reason': reason,
        'status_changed_at': statusChangedAt,
        'revision': revision,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory TiffinEntryRow.fromMap(Map<String, dynamic> m) => TiffinEntryRow(
        id: m['id'] as String,
        providerId: m['provider_id'] as String,
        periodId: m['period_id'] as String,
        entryDate: m['entry_date'] as String,
        slotName: m['slot_name'] as String,
        slotKey: m['slot_key'] as String,
        scheduledMinutes: _i(m['scheduled_minutes']),
        status: m['status'] as String,
        actualMinutes: _iN(m['actual_minutes']),
        rememberedActualMinutes: _iN(m['remembered_actual_minutes']),
        reason: m['reason'] as String?,
        statusChangedAt: _i(m['status_changed_at']),
        revision: _iN(m['revision']) ?? 1,
        createdAt: _i(m['created_at']),
        updatedAt: _i(m['updated_at']),
      );
}

class TiffinLedgerRow {
  final String id;
  final String providerId;
  final String periodId;
  final String? entryId;
  final String entryType;
  final int amount;
  final String ledgerDate;
  final int createdAt;

  const TiffinLedgerRow({
    required this.id,
    required this.providerId,
    required this.periodId,
    this.entryId,
    required this.entryType,
    required this.amount,
    required this.ledgerDate,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'provider_id': providerId,
        'period_id': periodId,
        'entry_id': entryId,
        'entry_type': entryType,
        'amount': amount,
        'ledger_date': ledgerDate,
        'created_at': createdAt,
      };

  factory TiffinLedgerRow.fromMap(Map<String, dynamic> m) => TiffinLedgerRow(
        id: m['id'] as String,
        providerId: m['provider_id'] as String,
        periodId: m['period_id'] as String,
        entryId: m['entry_id'] as String?,
        entryType: m['entry_type'] as String,
        amount: _i(m['amount']),
        ledgerDate: m['ledger_date'] as String,
        createdAt: _i(m['created_at']),
      );
}

class TiffinBulkRow {
  final String id;
  final String providerId;
  final String startDate;
  final String endDate;
  final String scopeType; // 'all' | 'slots'
  final List<String>? scopeSlotKeys; // null when scopeType == 'all'
  final String? reason;
  final int affectedCount;
  final int createdAt;
  final int? undoneAt;

  const TiffinBulkRow({
    required this.id,
    required this.providerId,
    required this.startDate,
    required this.endDate,
    required this.scopeType,
    this.scopeSlotKeys,
    this.reason,
    required this.affectedCount,
    required this.createdAt,
    this.undoneAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'provider_id': providerId,
        'start_date': startDate,
        'end_date': endDate,
        'scope_type': scopeType,
        'scope_slot_keys':
            scopeSlotKeys == null ? null : jsonEncode(scopeSlotKeys),
        'reason': reason,
        'affected_count': affectedCount,
        'created_at': createdAt,
        'undone_at': undoneAt,
      };

  factory TiffinBulkRow.fromMap(Map<String, dynamic> m) {
    final keys = m['scope_slot_keys'] as String?;
    return TiffinBulkRow(
      id: m['id'] as String,
      providerId: m['provider_id'] as String,
      startDate: m['start_date'] as String,
      endDate: m['end_date'] as String,
      scopeType: m['scope_type'] as String,
      scopeSlotKeys:
          keys == null ? null : (jsonDecode(keys) as List).cast<String>(),
      reason: m['reason'] as String?,
      affectedCount: _i(m['affected_count']),
      createdAt: _i(m['created_at']),
      undoneAt: _iN(m['undone_at']),
    );
  }
}

class TiffinBulkChangeRow {
  final String bulkId;
  final String entryId;
  final String periodId;
  final bool existedBefore;
  final String? prevStatus;
  final int? prevActualMinutes;
  final int? prevRememberedMinutes;
  final String? prevReason;
  final int revisionAfter;

  const TiffinBulkChangeRow({
    required this.bulkId,
    required this.entryId,
    required this.periodId,
    required this.existedBefore,
    this.prevStatus,
    this.prevActualMinutes,
    this.prevRememberedMinutes,
    this.prevReason,
    required this.revisionAfter,
  });

  Map<String, dynamic> toMap() => {
        'bulk_id': bulkId,
        'entry_id': entryId,
        'period_id': periodId,
        'existed_before': existedBefore ? 1 : 0,
        'prev_status': prevStatus,
        'prev_actual_minutes': prevActualMinutes,
        'prev_remembered_minutes': prevRememberedMinutes,
        'prev_reason': prevReason,
        'revision_after': revisionAfter,
      };

  factory TiffinBulkChangeRow.fromMap(Map<String, dynamic> m) =>
      TiffinBulkChangeRow(
        bulkId: m['bulk_id'] as String,
        entryId: m['entry_id'] as String,
        periodId: m['period_id'] as String,
        existedBefore: _i(m['existed_before']) == 1,
        prevStatus: m['prev_status'] as String?,
        prevActualMinutes: _iN(m['prev_actual_minutes']),
        prevRememberedMinutes: _iN(m['prev_remembered_minutes']),
        prevReason: m['prev_reason'] as String?,
        revisionAfter: _i(m['revision_after']),
      );
}
