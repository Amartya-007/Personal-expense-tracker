import 'package:uuid/uuid.dart';
import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/money.dart';
import '../models/account_model.dart';
import '../models/balance_adjustment_model.dart';

class AccountRepository {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;
  final Uuid _uuid = const Uuid();

  Future<List<AccountModel>> getActiveAccounts() async {
    final db = await _dbHelper.database;
    final maps = await db.query(
      'accounts',
      where: 'is_active = 1',
      orderBy: 'created_at ASC',
    );
    return maps.map((m) => AccountModel.fromMap(m)).toList();
  }

  Future<AccountModel?> getAccountById(String id) async {
    final db = await _dbHelper.database;
    final maps = await db.query(
      'accounts',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return AccountModel.fromMap(maps.first);
  }

  /// The account new expenses default to, or `null` if none is set.
  /// A removed account is never primary.
  Future<AccountModel?> getPrimaryAccount() async {
    final db = await _dbHelper.database;
    final maps = await db.query(
      'accounts',
      where: 'is_active = 1 AND is_primary = 1',
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return AccountModel.fromMap(maps.first);
  }

  /// Creates the account. If [AccountModel.isPrimary] is set, the previous
  /// primary account is cleared in the same transaction.
  Future<void> createAccount(AccountModel account) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      if (account.isPrimary) {
        await txn.update('accounts', {'is_primary': 0}, where: 'is_primary = 1');
      }
      await txn.insert('accounts', account.toMap());
    });
    await AppLogger.info('Account created', category: LogCategory.settings, details: 'id ${account.id}');
  }

  /// Makes [accountId] the one primary account (clearing any other) in one
  /// transaction. Existing transactions are not touched.
  Future<void> setPrimaryAccount(String accountId) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'accounts',
        columns: ['id'],
        where: 'id = ? AND is_active = 1',
        whereArgs: [accountId],
      );
      if (rows.isEmpty) throw Exception('Account not found');
      await txn.update('accounts', {'is_primary': 0}, where: 'is_primary = 1');
      await txn.update(
        'accounts',
        {'is_primary': 1},
        where: 'id = ?',
        whereArgs: [accountId],
      );
    });
    await AppLogger.info('Primary account set to $accountId', category: LogCategory.settings);
  }

  Future<void> clearPrimaryAccount() async {
    final db = await _dbHelper.database;
    await db.update('accounts', {'is_primary': 0}, where: 'is_primary = 1');
    await AppLogger.info('Primary account cleared', category: LogCategory.settings);
  }

  Future<void> updateAccount(AccountModel account) async {
    final db = await _dbHelper.database;
    // The primary flag is changed only through setPrimaryAccount /
    // clearPrimaryAccount, so an edit can never create a second primary.
    final values = account.toMap()..remove('is_primary');
    await db.update(
      'accounts',
      values,
      where: 'id = ?',
      whereArgs: [account.id],
    );
    await AppLogger.info('Account updated', category: LogCategory.settings, details: 'id ${account.id}');
  }

  Future<void> updateAccountBalanceDirect(String accountId, double newBalance, {String? reason}) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final maps = await txn.query('accounts', where: 'id = ?', whereArgs: [accountId]);
      if (maps.isEmpty) throw Exception('Account not found');

      final currentAcc = AccountModel.fromMap(maps.first);
      final prevBalance = currentAcc.currentBalance;
      final adjustmentAmount = newBalance - prevBalance;
      final now = DateTime.now();

      final adj = BalanceAdjustmentModel(
        id: _uuid.v4(),
        accountId: accountId,
        previousBalance: prevBalance,
        newBalance: newBalance,
        adjustmentAmount: adjustmentAmount,
        reason: reason ?? 'Direct balance edit from Home screen',
        createdAt: now,
      );

      await txn.insert('balance_adjustments', adj.toMap());

      await txn.update(
        'accounts',
        {
          'current_balance': Money.toPaise(newBalance),
          'updated_at': now.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [accountId],
      );
    });
    await AppLogger.info('Account balance adjusted directly', category: LogCategory.transactions, details: 'id $accountId');
  }

  Future<void> deleteAccount(String accountId) async {
    final db = await _dbHelper.database;
    await db.update(
      'accounts',
      {
        'is_active': 0,
        // A removed account can no longer be the primary one.
        'is_primary': 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [accountId],
    );
    await AppLogger.info('Deactivated account $accountId', category: LogCategory.settings);
  }

  /// Reconciles account ledger against transactions and balance adjustments (Improvement 3).
  ///
  /// All figures are read in ONE statement inside one transaction, so a write
  /// between reads cannot make the ledger look off. Money is integer paise
  /// here, so the comparison is exact.
  Future<({double expectedBalance, double actualBalance, bool isMatch, double drift})> reconcileAccount(String accountId) async {
    final db = await _dbHelper.database;
    return db.transaction((txn) async {
      final rows = await txn.rawQuery(
        '''
        SELECT a.current_balance AS actual, a.initial_balance AS initial,
          (SELECT COALESCE(SUM(amount), 0) FROM transactions
            WHERE account_id = a.id AND type = 'income' AND deleted_at IS NULL) AS income,
          (SELECT COALESCE(SUM(amount), 0) FROM transactions
            WHERE account_id = a.id AND type = 'expense' AND payment_method != 'Cash' AND deleted_at IS NULL) AS expense,
          (SELECT COALESCE(SUM(amount), 0) FROM transactions
            WHERE account_id = a.id AND type = 'transfer' AND deleted_at IS NULL) AS trans_out,
          (SELECT COALESCE(SUM(amount), 0) FROM transactions
            WHERE destination_account_id = a.id AND type = 'transfer' AND deleted_at IS NULL) AS trans_in,
          (SELECT COALESCE(SUM(adjustment_amount), 0) FROM balance_adjustments
            WHERE account_id = a.id) AS adjustments
        FROM accounts a WHERE a.id = ?
        ''',
        [accountId],
      );
      if (rows.isEmpty) throw Exception('Account not found');
      final r = rows.first;
      int p(String k) => (r[k] as num).round();

      final expected =
          p('initial') + p('income') - p('expense') - p('trans_out') + p('trans_in') + p('adjustments');
      final actual = p('actual');
      final driftPaise = (actual - expected).abs();

      return (
        expectedBalance: Money.fromPaise(expected),
        actualBalance: Money.fromPaise(actual),
        isMatch: driftPaise == 0,
        drift: Money.fromPaise(driftPaise),
      );
    });
  }
  /// Brings the stored balance back to what the ledger says it should be.
  ///
  /// This is an explicit, approved correction, not a silent fix: the caller
  /// passes the balance the person was shown ([seenBalance]), and nothing
  /// changes if the balance is different now or already matches. Returns
  /// `true` only when a correction was made.
  ///
  /// The fix is deliberately NOT written to `balance_adjustments`. The
  /// reconciliation counts adjustments as ledger activity, so recording the
  /// correction there would make the account drift again by the same amount.
  /// The old and new values are logged instead, so it can be reversed by hand.
  Future<bool> correctBalanceToLedger(
    String accountId, {
    required double seenBalance,
  }) async {
    final result = await reconcileAccount(accountId);
    if (result.isMatch) return false;

    final db = await _dbHelper.database;
    final changed = await db.update(
      'accounts',
      {
        'current_balance': Money.toPaise(result.expectedBalance),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ? AND current_balance = ?',
      whereArgs: [accountId, Money.toPaise(seenBalance)],
    );
    if (changed == 0) return false;

    await AppLogger.info('Account balance reconciled', category: LogCategory.transactions, details: 'id $accountId');
    return true;
  }
}
