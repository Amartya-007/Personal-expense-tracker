import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../data/models/budget_model.dart';
import '../../data/repositories/budget_repository.dart';
import '../../services/analytics/budget_history.dart';
import 'insights_providers.dart';

final budgetRepositoryProvider = Provider((ref) => BudgetRepository());

class BudgetListNotifier extends StateNotifier<AsyncValue<List<BudgetModel>>> {
  final BudgetRepository _repository;

  BudgetListNotifier(this._repository) : super(const AsyncValue.loading()) {
    loadBudgets();
  }

  Future<void> loadBudgets() async {
    // Keep showing existing data while reloading so lists don't blink.
    if (!state.hasValue) state = const AsyncValue.loading();
    try {
      final list = await _repository.getActiveBudgets();
      state = AsyncValue.data(list);
    } catch (e, st) {
      // Covers the spent-amount calculation done while loading budgets.
      await AppLogger.error(
        'Budget calculation failed',
        category: LogCategory.budgets,
        error: e,
        stackTrace: st,
      );
      state = AsyncValue.error(e, st);
    }
  }

  /// Runs a budget write; logs and rethrows if it fails.
  Future<void> _logFailure(String action, Future<void> Function() run) async {
    try {
      await run();
    } catch (e, st) {
      await AppLogger.error(
        'Budget $action failed',
        category: LogCategory.budgets,
        error: e,
        stackTrace: st,
      );
      rethrow;
    }
  }

  Future<void> createBudget(BudgetModel budget) async {
    await _logFailure('create', () => _repository.createBudget(budget));
    await loadBudgets();
  }

  Future<void> updateBudget(BudgetModel budget) async {
    await _logFailure('update', () => _repository.updateBudget(budget));
    await loadBudgets();
  }

  Future<void> deleteBudget(String id) async {
    await _logFailure('delete', () => _repository.deleteBudget(id));
    await loadBudgets();
  }
}

final budgetListProvider =
    StateNotifierProvider<BudgetListNotifier, AsyncValue<List<BudgetModel>>>((
      ref,
    ) {
      final repo = ref.watch(budgetRepositoryProvider);
      return BudgetListNotifier(repo);
    });

/// Key for [suggestedBudgetLimitProvider]: the category and the period
/// ('weekly'/'monthly'/'yearly') the user is creating a budget for.
typedef BudgetSuggestionKey = ({String categoryId, String period});

/// The selected category's ACTUAL spend in the PREVIOUS period of the same
/// type, used to seed the "Suggested limit" hint on the budget form.
///
/// Shifts `now` back one whole period, re-derives the calendar-aligned window
/// via [BudgetRepository.currentWindow], then reads that category's total with
/// [AnalyticsService.categorySpend] (0.0 when it had no spend in that window).
final suggestedBudgetLimitProvider =
    FutureProvider.autoDispose.family<double, BudgetSuggestionKey>((ref, key) async {
      final now = DateTime.now();
      final shifted = shiftNowBack(key.period, 1, now);
      final window = BudgetRepository.currentWindow(
        key.period,
        now,
        now,
        now: shifted,
      );
      final spend = await ref
          .watch(analyticsServiceProvider)
          .categorySpend(key.categoryId, [window]);
      return spend.first;
    });

/// Key for [budgetHistoryProvider].
typedef BudgetHistoryKey = ({String categoryId, String period, double limit});

/// The last [_historyPeriods] completed periods' used-% for a budget,
/// most-recent-first.
///
/// For each of the last N windows it shifts `now` back k periods (via
/// [shiftNowBack]) and re-derives the calendar-aligned window with
/// [BudgetRepository.currentWindow]. One [AnalyticsService.categorySpend] call
/// reads the category's spend for all windows, and the percentage/label math
/// stays in the pure [budgetHistory] helper. Auto-disposed and invalidated on
/// every data refresh, so it never shows stale numbers.
const int _historyPeriods = 3;

final budgetHistoryProvider = FutureProvider.autoDispose
    .family<List<BudgetPeriodUsage>, BudgetHistoryKey>((ref, key) async {
      final now = DateTime.now();
      final service = ref.watch(analyticsServiceProvider);
      final monthLabel = DateFormat('MMM');

      final windows = [
        for (var k = 1; k <= _historyPeriods; k++)
          BudgetRepository.currentWindow(
            key.period,
            now,
            now,
            now: shiftNowBack(key.period, k, now),
          ),
      ];
      final spends = await service.categorySpend(key.categoryId, windows);
      final labels = [
        for (final w in windows) _historyLabel(key.period, w.start, monthLabel),
      ];

      return budgetHistory(spends: spends, labels: labels, limit: key.limit);
    });
/// Compact label for a past window: month name for monthly, a short date for
/// weekly, and the year for yearly.
String _historyLabel(String period, DateTime start, DateFormat monthLabel) {
  switch (period) {
    case 'weekly':
      return DateFormat('d MMM').format(start);
    case 'yearly':
      return '${start.year}';
    case 'monthly':
    default:
      return monthLabel.format(start);
  }
}
