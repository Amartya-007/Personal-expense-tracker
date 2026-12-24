import '../../core/utils/money.dart';

class BalanceAdjustmentModel {
  final String id;
  final String accountId;
  final double previousBalance;
  final double newBalance;
  final double adjustmentAmount;
  final String? reason;
  final DateTime createdAt;

  BalanceAdjustmentModel({
    required this.id,
    required this.accountId,
    required this.previousBalance,
    required this.newBalance,
    required this.adjustmentAmount,
    this.reason,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'account_id': accountId,
      'previous_balance': Money.toPaise(previousBalance),
      'new_balance': Money.toPaise(newBalance),
      'adjustment_amount': Money.toPaise(adjustmentAmount),
      'reason': reason,
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

  factory BalanceAdjustmentModel.fromMap(Map<String, dynamic> map) {
    return BalanceAdjustmentModel(
      id: map['id'] as String,
      accountId: map['account_id'] as String,
      previousBalance: Money.fromPaise((map['previous_balance'] as num).round()),
      newBalance: Money.fromPaise((map['new_balance'] as num).round()),
      adjustmentAmount: Money.fromPaise((map['adjustment_amount'] as num).round()),
      reason: map['reason'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as num).toInt(),
      ),
    );
  }
}
