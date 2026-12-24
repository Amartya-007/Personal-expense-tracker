import 'dart:math' as math;

import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/money.dart';
import '../../data/models/analytics_summary_model.dart';
import '../../data/models/spending_forecast_model.dart';

/// Rupees from a paise SQL value; null (empty SUM) is 0.
double _rupees(Object? paise) => Money.rupeesFromDb(paise) ?? 0.0;

class AnalyticsService {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;

  Future<AnalyticsSummaryModel> getAnalytics({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    try {
      final db = await _dbHelper.database;
      final startMs = startDate.millisecondsSinceEpoch;
      final endMs = endDate.millisecondsSinceEpoch;

      // One snapshot for all five reads so the totals agree with the breakdowns.
      return await db.transaction((txn) async {
        final totalsRes = await txn.rawQuery(
          '''
          SELECT type, SUM(amount) as total FROM transactions
          WHERE type IN ('income', 'expense') AND date >= ? AND date <= ?
            AND deleted_at IS NULL
          GROUP BY type
        ''',
          [startMs, endMs],
        );
        var totalIncome = 0.0;
        var totalExpense = 0.0;
        for (final r in totalsRes) {
          if (r['type'] == 'income') totalIncome = _rupees(r['total']);
          if (r['type'] == 'expense') totalExpense = _rupees(r['total']);
        }
        final netSavings = totalIncome - totalExpense;

        // Spending without a category (or whose category was removed) shows as
        // "Uncategorized" so the breakdown adds up to the expense total.
        final catRes = await txn.rawQuery(
          '''
          SELECT
            COALESCE(cat.id, 'uncategorized') as category_id,
            COALESCE(cat.name, 'Uncategorized') as category_name,
            cat.icon as category_icon,
            cat.color as category_color,
            SUM(sub.amt) as total_amount
          FROM (
            SELECT t.category_id AS category_id, t.date AS date, t.amount AS amt
            FROM transactions t
            WHERE t.type = 'expense' AND t.deleted_at IS NULL
              AND t.date >= ? AND t.date <= ?
              AND NOT EXISTS (SELECT 1 FROM transaction_splits x WHERE x.transaction_id = t.id)
            UNION ALL
            SELECT s.category_id, t.date, s.amount
            FROM transaction_splits s
            INNER JOIN transactions t ON s.transaction_id = t.id
            WHERE t.type = 'expense' AND t.deleted_at IS NULL
              AND t.date >= ? AND t.date <= ?
          ) sub
          LEFT JOIN categories cat ON sub.category_id = cat.id
          GROUP BY COALESCE(cat.id, 'uncategorized')
          ORDER BY total_amount DESC
        ''',
          [startMs, endMs, startMs, endMs],
        );

        final categoryBreakdown = <CategorySpending>[];
        for (final row in catRes) {
          final amt = _rupees(row['total_amount']);
          final pct = totalExpense > 0 ? (amt / totalExpense) : 0.0;
          categoryBreakdown.add(
            CategorySpending(
              categoryId: row['category_id'] as String,
              categoryName: row['category_name'] as String,
              categoryIcon: (row['category_icon'] as String?) ?? 'category',
              categoryColor: (row['category_color'] as int?) ?? 0xFF9E9E9E,
              totalAmount: amt,
              percentage: pct,
            ),
          );
        }

        final pmRes = await txn.rawQuery(
          '''
          SELECT payment_method, SUM(amount) as total_amount
          FROM transactions
          WHERE type = 'expense' AND date >= ? AND date <= ? AND deleted_at IS NULL
          GROUP BY payment_method
          ORDER BY total_amount DESC
        ''',
          [startMs, endMs],
        );

        final paymentMethodBreakdown = pmRes
            .map(
              (r) => PaymentMethodSpending(
                paymentMethod: (r['payment_method'] as String?) ?? 'Unknown',
                totalAmount: _rupees(r['total_amount']),
              ),
            )
            .toList();

        final accRes = await txn.rawQuery(
          '''
          SELECT a.id as account_id, a.name as account_name, SUM(t.amount) as total_amount
          FROM transactions t
          INNER JOIN accounts a ON t.account_id = a.id
          WHERE t.type = 'expense' AND t.date >= ? AND t.date <= ? AND t.deleted_at IS NULL
          GROUP BY a.id
          ORDER BY total_amount DESC
        ''',
          [startMs, endMs],
        );

        final accountBreakdown = accRes
            .map(
              (r) => AccountSpending(
                accountId: r['account_id'] as String,
                accountName: r['account_name'] as String,
                totalAmount: _rupees(r['total_amount']),
              ),
            )
            .toList();

        return AnalyticsSummaryModel(
          totalIncome: totalIncome,
          totalExpense: totalExpense,
          netSavings: netSavings,
          categoryBreakdown: categoryBreakdown,
          paymentMethodBreakdown: paymentMethodBreakdown,
          accountBreakdown: accountBreakdown,
        );
      });
    } catch (e, stack) {
      await AppLogger.error(
        'getAnalytics failed',
        error: e,
        stackTrace: stack,
        category: LogCategory.app,
      );
      return AnalyticsSummaryModel(
        totalIncome: 0,
        totalExpense: 0,
        netSavings: 0,
        categoryBreakdown: [],
        paymentMethodBreakdown: [],
        accountBreakdown: [],
      );
    }
  }

  /// Spend of one category (split lines included) in each of [windows], in one
  /// query. The result is parallel to [windows].
  Future<List<double>> categorySpend(
    String categoryId,
    List<({DateTime start, DateTime end})> windows,
  ) async {
    if (windows.isEmpty) return const [];
    final db = await _dbHelper.database;
    var minStart = windows.first.start.millisecondsSinceEpoch;
    var maxEnd = windows.first.end.millisecondsSinceEpoch;
    for (final w in windows) {
      final s = w.start.millisecondsSinceEpoch;
      final e = w.end.millisecondsSinceEpoch;
      if (s < minStart) minStart = s;
      if (e > maxEnd) maxEnd = e;
    }

    final cols = [
      for (var i = 0; i < windows.length; i++)
        'SUM(CASE WHEN date >= ? AND date <= ? THEN amt END) AS w$i',
    ];
    final res = await db.rawQuery(
      '''
      SELECT ${cols.join(', ')} FROM (
        SELECT t.category_id AS category_id, t.date AS date, t.amount AS amt
        FROM transactions t
        WHERE t.type = 'expense' AND t.deleted_at IS NULL
          AND t.category_id = ? AND t.date >= ? AND t.date <= ?
          AND NOT EXISTS (SELECT 1 FROM transaction_splits x WHERE x.transaction_id = t.id)
        UNION ALL
        SELECT s.category_id, t.date, s.amount
        FROM transaction_splits s
        INNER JOIN transactions t ON s.transaction_id = t.id
        WHERE t.type = 'expense' AND t.deleted_at IS NULL
          AND s.category_id = ? AND t.date >= ? AND t.date <= ?
      )
      ''',
      [
        for (final w in windows) ...[
          w.start.millisecondsSinceEpoch,
          w.end.millisecondsSinceEpoch,
        ],
        categoryId,
        minStart,
        maxEnd,
        categoryId,
        minStart,
        maxEnd,
      ],
    );
    final row = res.first;
    return [for (var i = 0; i < windows.length; i++) _rupees(row['w$i'])];
  }

  Future<SpendingForecastModel> calculateMonthEndForecast() async {
    try {
      final db = await _dbHelper.database;
      final now = DateTime.now();
      final monthStart = DateTime(now.year, now.month, 1);
      final monthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59, 999);
      final startMs = monthStart.millisecondsSinceEpoch;
      final endMs = monthEnd.millisecondsSinceEpoch;
      final todayMs = now.millisecondsSinceEpoch;

      final expRes = await db.rawQuery(
        '''
        SELECT SUM(amount) as total FROM transactions
        WHERE type = 'expense' AND date >= ? AND date <= ? AND deleted_at IS NULL
      ''',
        [startMs, todayMs],
      );
      final actualSpentSoFar = _rupees(expRes.first['total']);

      final budgetRes = await db.rawQuery('''
        SELECT SUM(amount) as total FROM budgets
        WHERE period = 'monthly'
      ''');
      final monthlyBudgetLimit = _rupees(budgetRes.first['total']);

      final daysElapsed = math.max(1, now.day);
      final totalDaysInMonth = monthEnd.day;
      final dailyRunRate = actualSpentSoFar / daysElapsed;
      final remainingDays = math.max(0, totalDaysInMonth - daysElapsed);

      final recurringRes = await db.rawQuery(
        '''
        SELECT SUM(amount) as total FROM recurring_payments
        WHERE is_active = 1 AND next_due_date >= ? AND next_due_date <= ?
      ''',
        [todayMs, endMs],
      );
      final remainingRecurringDue = _rupees(recurringRes.first['total']);

      final projectedTotalSpend =
          actualSpentSoFar +
          (dailyRunRate * remainingDays) +
          remainingRecurringDue;

      return SpendingForecastModel(
        actualSpentSoFar: actualSpentSoFar,
        projectedTotalSpend: projectedTotalSpend,
        dailyRunRate: dailyRunRate,
        monthlyBudgetLimit: monthlyBudgetLimit,
        daysElapsed: daysElapsed,
        totalDaysInMonth: totalDaysInMonth,
        remainingRecurringDue: remainingRecurringDue,
      );
    } catch (_) {
      return SpendingForecastModel(
        actualSpentSoFar: 0,
        projectedTotalSpend: 0,
        dailyRunRate: 0,
        monthlyBudgetLimit: 0,
        daysElapsed: 1,
        totalDaysInMonth: 30,
        remainingRecurringDue: 0,
      );
    }
  }

  Future<List<double>> getDailySpendingTrend({
    required DateTime startDate,
    required DateTime endDate,
    int dataPoints = 8,
  }) async {
    try {
      final db = await _dbHelper.database;
      final startMs = startDate.millisecondsSinceEpoch;
      final endMs = endDate.millisecondsSinceEpoch;
      final duration = endMs - startMs;
      if (duration <= 0) return List.filled(dataPoints, 0.0);
      final step = duration ~/ dataPoints;
      if (step <= 0) return List.filled(dataPoints, 0.0);

      // Integer paise are summed per bucket in SQL; the last bucket also takes
      // the rows at the very end of the range.
      final res = await db.rawQuery(
        '''
        SELECT MIN(?, MAX(0, (date - ?) / ?)) AS bucket, SUM(amount) AS total
        FROM transactions
        WHERE type = 'expense' AND date >= ? AND date <= ? AND deleted_at IS NULL
        GROUP BY bucket
        ''',
        [dataPoints - 1, startMs, step, startMs, endMs],
      );

      final spots = List.filled(dataPoints, 0.0);
      for (final row in res) {
        spots[(row['bucket'] as num).toInt()] = _rupees(row['total']);
      }
      return spots;
    } catch (_) {
      return List.filled(dataPoints, 0.0);
    }
  }

  Future<List<String>> getHomeInsights() async {
    try {
      final now = DateTime.now();
      final weekStart = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(Duration(days: now.weekday - 1));

      final db = await _dbHelper.database;

      final foodRes = await db.rawQuery(
        '''
        SELECT SUM(t.amount) as total
        FROM transactions t
        INNER JOIN categories c ON t.category_id = c.id
        WHERE LOWER(c.name) LIKE '%food%'
          AND t.type = 'expense'
          AND t.date >= ?
          AND t.deleted_at IS NULL
      ''',
        [weekStart.millisecondsSinceEpoch],
      );

      final foodAmt = _rupees(foodRes.first['total']);

      final forecast = await calculateMonthEndForecast();

      final insights = <String>[];
      if (foodAmt > 0) {
        insights.add(
          'You spent ${CurrencyFormatter.format(foodAmt)} on Food this week.',
        );
      }
      if (forecast.monthlyBudgetLimit > 0) {
        if (forecast.isOverBudget) {
          insights.add(
            '⚠️ Projected to exceed monthly budget by ${CurrencyFormatter.format(forecast.varianceFromBudget)}.',
          );
        } else {
          insights.add(
            '✅ On track for month-end (projected spend: ${CurrencyFormatter.format(forecast.projectedTotalSpend)}).',
          );
        }
      }

      if (insights.isEmpty) {
        insights.add(
          'Log your expenses to unlock personalized spending forecasts.',
        );
      }

      return insights;
    } catch (e, stack) {
      await AppLogger.error(
        'getHomeInsights failed',
        error: e,
        stackTrace: stack,
        category: LogCategory.app,
      );
      return ['Unable to load insights right now.'];
    }
  }
}
