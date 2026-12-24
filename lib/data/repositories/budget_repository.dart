import 'package:sqflite/sqflite.dart';

import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/money.dart';
import '../models/budget_model.dart';

class BudgetRepository {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;

  /// Calendar-aligned window for a budget's current period: weekly is
  /// Monday to Sunday, monthly the calendar month, yearly the calendar year.
  /// Custom budgets keep their stored range.
  static ({DateTime start, DateTime end}) currentWindow(
    String period,
    DateTime storedStart,
    DateTime storedEnd, {
    DateTime? now,
  }) {
    final n = now ?? DateTime.now();
    switch (period) {
      case 'weekly':
        final monday = DateTime(n.year, n.month, n.day - (n.weekday - 1));
        return (
          start: monday,
          end: DateTime(
            monday.year,
            monday.month,
            monday.day + 6,
            23,
            59,
            59,
            999,
          ),
        );
      case 'monthly':
        return (
          start: DateTime(n.year, n.month, 1),
          end: DateTime(n.year, n.month + 1, 0, 23, 59, 59, 999),
        );
      case 'yearly':
        return (
          start: DateTime(n.year, 1, 1),
          end: DateTime(n.year, 12, 31, 23, 59, 59, 999),
        );
      default:
        return (start: storedStart, end: storedEnd);
    }
  }

  Future<List<BudgetModel>> getActiveBudgets() async {
    final db = await _dbHelper.database;
    final sql = '''
      SELECT 
        b.*,
        c.name as category_name,
        c.icon as category_icon,
        c.color as category_color
      FROM budgets b
      INNER JOIN categories c ON b.category_id = c.id
      ORDER BY b.created_at DESC
    ''';
    final maps = await db.rawQuery(sql);
    if (maps.isEmpty) return [];

    final now = DateTime.now();
    final items =
        <
          ({Map<String, dynamic> map, ({DateTime start, DateTime end}) window})
        >[];
    for (final map in maps) {
      final period = (map['period'] as String?) ?? 'monthly';
      final storedStart = DateTime.fromMillisecondsSinceEpoch(
        map['start_date'] as int,
      );
      final storedEnd = DateTime.fromMillisecondsSinceEpoch(
        map['end_date'] as int,
      );
      final window = currentWindow(period, storedStart, storedEnd, now: now);
      items.add((map: map, window: window));
    }

    final spentAmounts = await _spentForWindows(db, [
      for (final item in items)
        (
          categoryId: item.map['category_id'] as String,
          start: item.window.start.millisecondsSinceEpoch,
          end: item.window.end.millisecondsSinceEpoch,
        ),
    ]);

    final budgets = <BudgetModel>[];
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final spentAmount = spentAmounts[i];
      budgets.add(
        BudgetModel.fromMap(
          item.map,
          spentAmount: spentAmount,
        ).copyWith(startDate: item.window.start, endDate: item.window.end),
      );
    }

    return budgets;
  }

  /// Spend per (category, window) for every budget in ONE statement: the
  /// expense lines (split lines included) are built once and each budget adds
  /// a scalar sum over them. Money columns are paise; the result is rupees,
  /// parallel to [requests].
  Future<List<double>> _spentForWindows(
    DatabaseExecutor db,
    List<({String categoryId, int start, int end})> requests,
  ) async {
    if (requests.isEmpty) return const [];
    var minStart = requests.first.start;
    var maxEnd = requests.first.end;
    for (final r in requests) {
      if (r.start < minStart) minStart = r.start;
      if (r.end > maxEnd) maxEnd = r.end;
    }

    final sums = [
      for (var i = 0; i < requests.length; i++)
        '(SELECT SUM(amt) FROM lines WHERE category_id = ? AND date >= ? AND date <= ?) AS s$i',
    ];
    final res = await db.rawQuery(
      '''
      WITH lines AS (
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
      )
      SELECT ${sums.join(', ')}
    ''',
      [
        minStart,
        maxEnd,
        minStart,
        maxEnd,
        for (final r in requests) ...[r.categoryId, r.start, r.end],
      ],
    );
    final row = res.first;
    return [
      for (var i = 0; i < requests.length; i++)
        Money.rupeesFromDb(row['s$i']) ?? 0.0,
    ];
  }
  Future<void> createBudget(BudgetModel budget) async {
    final db = await _dbHelper.database;
    await db.insert('budgets', budget.toMap());
    await AppLogger.info(
      'Budget created',
      category: LogCategory.budgets,
      details: 'id ${budget.id}, period ${budget.period}',
    );
  }

  Future<void> updateBudget(BudgetModel budget) async {
    final db = await _dbHelper.database;
    await db.update(
      'budgets',
      budget.toMap(),
      where: 'id = ?',
      whereArgs: [budget.id],
    );
    await AppLogger.info(
      'Updated budget ${budget.id}',
      category: LogCategory.budgets,
    );
  }

  Future<void> deleteBudget(String id) async {
    final db = await _dbHelper.database;
    await db.delete('budgets', where: 'id = ?', whereArgs: [id]);
    await AppLogger.info('Deleted budget $id', category: LogCategory.budgets);
  }
}
