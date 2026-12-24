import 'package:sqflite/sqflite.dart';

import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../models/category_model.dart';

class CategoryRepository {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;

  Future<List<CategoryModel>> getAllCategories() async {
    final db = await _dbHelper.database;
    final maps = await db.query('categories', orderBy: 'name ASC');
    return maps.map((m) => CategoryModel.fromMap(m)).toList();
  }

  Future<List<CategoryModel>> getCategoriesByType(String type) async {
    final db = await _dbHelper.database;
    final maps = await db.query(
      'categories',
      where: 'type = ?',
      whereArgs: [type],
      orderBy: 'name ASC',
    );
    return maps.map((m) => CategoryModel.fromMap(m)).toList();
  }

  Future<List<({String keyword, String categoryId})>> getCategoryRules() async {
    final db = await _dbHelper.database;
    final maps = await db.query(
      'category_rules',
      orderBy: 'LENGTH(keyword) DESC',
    );
    return maps
        .map(
          (m) => (
            keyword: (m['keyword'] as String).toLowerCase(),
            categoryId: m['category_id'] as String,
          ),
        )
        .toList();
  }

  Future<void> createCategory(CategoryModel category) async {
    final db = await _dbHelper.database;
    await db.insert('categories', category.toMap());
    await AppLogger.info(
      'Category created',
      category: LogCategory.settings,
      details: 'id ${category.id}',
    );
  }

  Future<void> updateCategory(CategoryModel category) async {
    final db = await _dbHelper.database;
    await db.update(
      'categories',
      category.toMap(),
      where: 'id = ?',
      whereArgs: [category.id],
    );
    await AppLogger.info(
      'Category updated',
      category: LogCategory.settings,
      details: 'id ${category.id}',
    );
  }

  /// How many rows of each kind still point at [categoryId]. Soft-deleted
  /// transactions count: they can be restored, so they must keep a category.
  Future<CategoryUsage> getUsage(
    String categoryId, {
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await _dbHelper.database;
    Future<int> count(String table) async =>
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM $table WHERE category_id = ?',
            [categoryId],
          ),
        ) ??
        0;
    return CategoryUsage(
      transactions: await count('transactions'),
      splits: await count('transaction_splits'),
      budgets: await count('budgets'),
      recurring: await count('recurring_payments'),
    );
  }

  /// Deletes a category. If anything still uses it, [replacementCategoryId] is
  /// required: transactions (including soft-deleted ones), split lines,
  /// recurring rules, budgets and auto-categorise rules move to it in the same
  /// DB transaction, so history is never deleted. Without a replacement a
  /// [CategoryInUseException] is thrown and nothing changes.
  ///
  /// When both categories have a budget for the same period, their limits are
  /// combined in paise and the old row is removed. Other budgets move intact.
  /// Returns how many budget rows were combined.
  Future<int> deleteCategory(
    String categoryId, {
    String? replacementCategoryId,
  }) async {
    final db = await _dbHelper.database;
    final merged = await db.transaction((txn) async {
      final usage = await getUsage(categoryId, txn: txn);
      var mergedBudgets = 0;
      if (usage.isUsed) {
        if (replacementCategoryId == null ||
            replacementCategoryId == categoryId) {
          throw CategoryInUseException(usage);
        }
        final exists = Sqflite.firstIntValue(
          await txn.rawQuery('SELECT COUNT(*) FROM categories WHERE id = ?', [
            replacementCategoryId,
          ]),
        );
        if (exists == 0) throw ArgumentError('Replacement category not found');

        for (final table in const [
          'transactions',
          'transaction_splits',
          'recurring_payments',
          'category_rules',
        ]) {
          await txn.update(
            table,
            {'category_id': replacementCategoryId},
            where: 'category_id = ?',
            whereArgs: [categoryId],
          );
        }
        final oldBudgets = await txn.query(
          'budgets',
          where: 'category_id = ?',
          whereArgs: [categoryId],
        );
        for (final oldBudget in oldBudgets) {
          final replacementBudgets = await txn.query(
            'budgets',
            columns: ['id', 'amount'],
            where: 'category_id = ? AND period = ?',
            whereArgs: [replacementCategoryId, oldBudget['period']],
            limit: 1,
          );
          if (replacementBudgets.isEmpty) {
            await txn.update(
              'budgets',
              {'category_id': replacementCategoryId},
              where: 'id = ?',
              whereArgs: [oldBudget['id']],
            );
            continue;
          }

          final replacementBudget = replacementBudgets.first;
          final combinedAmount =
              (replacementBudget['amount'] as num).round() +
              (oldBudget['amount'] as num).round();
          await txn.update(
            'budgets',
            {'amount': combinedAmount},
            where: 'id = ?',
            whereArgs: [replacementBudget['id']],
          );
          await txn.delete(
            'budgets',
            where: 'id = ?',
            whereArgs: [oldBudget['id']],
          );
          mergedBudgets++;
        }
      }
      await txn.delete('categories', where: 'id = ?', whereArgs: [categoryId]);
      return mergedBudgets;
    });
    await AppLogger.info(
      'Deleted category $categoryId',
      category: LogCategory.settings,
      details: merged > 0 ? '$merged budget(s) merged' : null,
    );
    return merged;
  }
}

/// Rows that still use a category (see [CategoryRepository.getUsage]).
class CategoryUsage {
  final int transactions;
  final int splits;
  final int budgets;
  final int recurring;

  const CategoryUsage({
    required this.transactions,
    required this.splits,
    required this.budgets,
    required this.recurring,
  });

  bool get isUsed => transactions + splits + budgets + recurring > 0;

  /// Rows that move when the category is replaced, e.g. "12 transactions,
  /// 1 budget".
  String get summary {
    final parts = <String>[
      if (transactions > 0)
        '$transactions transaction${transactions == 1 ? '' : 's'}',
      if (splits > 0) '$splits split line${splits == 1 ? '' : 's'}',
      if (budgets > 0) '$budgets budget${budgets == 1 ? '' : 's'}',
      if (recurring > 0)
        '$recurring recurring rule${recurring == 1 ? '' : 's'}',
    ];
    return parts.join(', ');
  }
}

/// Thrown by [CategoryRepository.deleteCategory] when the category is in use
/// and no replacement was given.
class CategoryInUseException implements Exception {
  final CategoryUsage usage;

  const CategoryInUseException(this.usage);

  @override
  String toString() =>
      'Category is still used by ${usage.summary}. Choose a replacement category.';
}
