import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/amount_input.dart';
import '../../core/utils/date_filters.dart';
import '../../core/utils/money.dart';
import '../../data/models/budget_model.dart';
import '../../data/models/transaction_model.dart';
import '../../data/repositories/transaction_repository.dart';
import '../../services/notifications/budget_alert_service.dart';
import 'account_providers.dart';
import 'budget_providers.dart';
import 'insights_providers.dart';
import 'receipt_providers.dart';
import 'tag_providers.dart';

final transactionRepositoryProvider = Provider(
  (ref) => TransactionRepository(),
);

enum TransactionSortOption {
  dateDesc, // Newest first
  dateAsc, // Oldest first
  amountDesc, // Highest amount first
  amountAsc, // Lowest amount first
  titleAsc, // Description A to Z
  titleDesc, // Description Z to A
}

class TransactionFilter {
  final String? searchQuery;
  final String? type; // 'expense', 'income', 'transfer' or null
  final String? datePeriod; // 'Today', 'This Month', etc. or 'Custom' or null
  final DateTimeRange? customDateRange;
  final double? minAmount;
  final double? maxAmount;
  final List<String> categoryIds; // includes 'uncategorized'
  final List<String> tagIds;
  final List<String> accountIds; // includes 'primary'
  final List<String> paymentMethods;
  final bool? hasReceipt;
  final bool? isRecurring;
  final bool? hasNote;
  final bool? hasLocation;
  final TransactionSortOption sortBy;

  const TransactionFilter({
    this.searchQuery,
    this.type,
    this.datePeriod,
    this.customDateRange,
    this.minAmount,
    this.maxAmount,
    this.categoryIds = const [],
    this.tagIds = const [],
    this.accountIds = const [],
    this.paymentMethods = const [],
    this.hasReceipt,
    this.isRecurring,
    this.hasNote,
    this.hasLocation,
    this.sortBy = TransactionSortOption.dateDesc,
  });

  bool get hasSearch => searchQuery != null && searchQuery!.trim().isNotEmpty;

  bool get hasAdvancedFilters =>
      (type != null && type!.isNotEmpty) ||
      (datePeriod != null &&
          datePeriod!.isNotEmpty &&
          datePeriod != DateFilters.all) ||
      customDateRange != null ||
      minAmount != null ||
      maxAmount != null ||
      categoryIds.isNotEmpty ||
      tagIds.isNotEmpty ||
      accountIds.isNotEmpty ||
      paymentMethods.isNotEmpty ||
      hasReceipt != null ||
      isRecurring != null ||
      hasNote != null ||
      hasLocation != null ||
      sortBy != TransactionSortOption.dateDesc;

  bool get hasAnyFilter => hasSearch || hasAdvancedFilters;

  int get activeFilterCount {
    int count = 0;
    if (type != null && type!.isNotEmpty) count++;
    if (datePeriod != null &&
        datePeriod!.isNotEmpty &&
        datePeriod != DateFilters.all) {
      count++;
    }
    if (minAmount != null || maxAmount != null) count++;
    if (categoryIds.isNotEmpty) count++;
    if (tagIds.isNotEmpty) count++;
    if (accountIds.isNotEmpty) count++;
    if (paymentMethods.isNotEmpty) count++;
    if (hasReceipt != null) count++;
    if (isRecurring != null) count++;
    if (hasNote != null) count++;
    if (hasLocation != null) count++;
    if (sortBy != TransactionSortOption.dateDesc) count++;
    return count;
  }

  DateTimeRange? get effectiveDateRange {
    return DateFilters.rangeFor(datePeriod, customRange: customDateRange);
  }

  TransactionFilter copyWith({
    String? searchQuery,
    bool clearSearch = false,
    String? type,
    bool clearType = false,
    String? datePeriod,
    bool clearDatePeriod = false,
    DateTimeRange? customDateRange,
    bool clearCustomDateRange = false,
    double? minAmount,
    bool clearMinAmount = false,
    double? maxAmount,
    bool clearMaxAmount = false,
    List<String>? categoryIds,
    List<String>? tagIds,
    List<String>? accountIds,
    List<String>? paymentMethods,
    bool? hasReceipt,
    bool clearReceipt = false,
    bool? isRecurring,
    bool clearRecurring = false,
    bool? hasNote,
    bool clearNote = false,
    bool? hasLocation,
    bool clearLocation = false,
    TransactionSortOption? sortBy,
  }) {
    return TransactionFilter(
      searchQuery: clearSearch ? null : (searchQuery ?? this.searchQuery),
      type: clearType ? null : (type ?? this.type),
      datePeriod: clearDatePeriod ? null : (datePeriod ?? this.datePeriod),
      customDateRange: clearCustomDateRange
          ? null
          : (customDateRange ?? this.customDateRange),
      minAmount: clearMinAmount ? null : (minAmount ?? this.minAmount),
      maxAmount: clearMaxAmount ? null : (maxAmount ?? this.maxAmount),
      categoryIds: categoryIds ?? this.categoryIds,
      tagIds: tagIds ?? this.tagIds,
      accountIds: accountIds ?? this.accountIds,
      paymentMethods: paymentMethods ?? this.paymentMethods,
      hasReceipt: clearReceipt ? null : (hasReceipt ?? this.hasReceipt),
      isRecurring: clearRecurring ? null : (isRecurring ?? this.isRecurring),
      hasNote: clearNote ? null : (hasNote ?? this.hasNote),
      hasLocation: clearLocation ? null : (hasLocation ?? this.hasLocation),
      sortBy: sortBy ?? this.sortBy,
    );
  }

  TransactionFilter clearAll() => const TransactionFilter();

  Map<String, dynamic> toMap() {
    return {
      'searchQuery': searchQuery,
      'type': type,
      'datePeriod': datePeriod,
      'customDateRangeStart': customDateRange?.start.millisecondsSinceEpoch,
      'customDateRangeEnd': customDateRange?.end.millisecondsSinceEpoch,
      'minAmount': minAmount,
      'maxAmount': maxAmount,
      'categoryIds': categoryIds,
      'tagIds': tagIds,
      'accountIds': accountIds,
      'paymentMethods': paymentMethods,
      'hasReceipt': hasReceipt,
      'isRecurring': isRecurring,
      'hasNote': hasNote,
      'hasLocation': hasLocation,
      'sortBy': sortBy.name,
    };
  }

  factory TransactionFilter.fromMap(Map<String, dynamic> map) {
    DateTimeRange? customRange;
    if (map['customDateRangeStart'] != null &&
        map['customDateRangeEnd'] != null) {
      customRange = DateTimeRange(
        start: DateTime.fromMillisecondsSinceEpoch(
          map['customDateRangeStart'] as int,
        ),
        end: DateTime.fromMillisecondsSinceEpoch(
          map['customDateRangeEnd'] as int,
        ),
      );
    }

    TransactionSortOption sort = TransactionSortOption.dateDesc;
    if (map['sortBy'] != null) {
      for (final s in TransactionSortOption.values) {
        if (s.name == map['sortBy']) {
          sort = s;
          break;
        }
      }
    }

    return TransactionFilter(
      searchQuery: map['searchQuery'] as String?,
      type: map['type'] as String?,
      datePeriod: map['datePeriod'] as String?,
      customDateRange: customRange,
      minAmount: (map['minAmount'] as num?)?.toDouble(),
      maxAmount: (map['maxAmount'] as num?)?.toDouble(),
      categoryIds:
          (map['categoryIds'] as List<dynamic>?)?.cast<String>() ?? const [],
      tagIds: (map['tagIds'] as List<dynamic>?)?.cast<String>() ?? const [],
      accountIds:
          (map['accountIds'] as List<dynamic>?)?.cast<String>() ?? const [],
      paymentMethods:
          (map['paymentMethods'] as List<dynamic>?)?.cast<String>() ?? const [],
      hasReceipt: map['hasReceipt'] as bool?,
      isRecurring: map['isRecurring'] as bool?,
      hasNote: map['hasNote'] as bool?,
      hasLocation: map['hasLocation'] as bool?,
      sortBy: sort,
    );
  }
}

class TransactionState {
  final List<TransactionModel> transactions;
  final bool isLoading;
  final bool hasMore;
  final TransactionFilter filter;
  final int totalCount;
  final double totalExpense;
  final double totalIncome;

  TransactionState({
    this.transactions = const [],
    this.isLoading = false,
    this.hasMore = true,
    this.filter = const TransactionFilter(),
    this.totalCount = 0,
    this.totalExpense = 0.0,
    this.totalIncome = 0.0,
  });

  // Legacy getters for backward compatibility
  String? get searchQuery => filter.searchQuery;
  String? get type => filter.type;
  String? get categoryId =>
      filter.categoryIds.isNotEmpty ? filter.categoryIds.first : null;
  String? get accountId =>
      filter.accountIds.isNotEmpty ? filter.accountIds.first : null;
  String? get paymentMethod =>
      filter.paymentMethods.isNotEmpty ? filter.paymentMethods.first : null;
  DateTimeRange? get dateRange => filter.effectiveDateRange;

  TransactionState copyWith({
    List<TransactionModel>? transactions,
    bool? isLoading,
    bool? hasMore,
    TransactionFilter? filter,
    int? totalCount,
    double? totalExpense,
    double? totalIncome,
  }) {
    return TransactionState(
      transactions: transactions ?? this.transactions,
      isLoading: isLoading ?? this.isLoading,
      hasMore: hasMore ?? this.hasMore,
      filter: filter ?? this.filter,
      totalCount: totalCount ?? this.totalCount,
      totalExpense: totalExpense ?? this.totalExpense,
      totalIncome: totalIncome ?? this.totalIncome,
    );
  }
}

class TransactionListNotifier extends StateNotifier<TransactionState> {
  final TransactionRepository _repository;
  final Ref _ref;

  TransactionListNotifier(this._repository, this._ref)
    : super(TransactionState()) {
    fetchInitial();
  }

  int _requestId = 0;
  bool _fetchingMore = false;

  static const int _pageSize = 30;

  /// One page for the current filter. With [after], the next page starts after it
  /// (keyset pagination) for all sort modes, so rows added or removed in between
  /// cannot repeat or skip a row.
  Future<List<TransactionModel>> _page({
    required int limit,
    TransactionModel? after,
  }) {
    final f = state.filter;
    final dateRange = f.effectiveDateRange;
    final keyset = after != null;
    return _repository.getTransactionsPaged(
      limit: limit,
      offset: after == null || keyset ? 0 : state.transactions.length,
      cursorDate: keyset ? after.date : null,
      cursorId: keyset ? after.id : null,
      cursorAmount: keyset ? Money.toPaise(after.amount) : null,
      cursorTitle: keyset ? after.description : null,
      type: f.type,
      categoryIds: f.categoryIds,
      tagIds: f.tagIds,
      accountIds: f.accountIds,
      paymentMethods: f.paymentMethods,
      startDate: dateRange?.start,
      endDate: dateRange?.end,
      minAmount: f.minAmount,
      maxAmount: f.maxAmount,
      hasReceipt: f.hasReceipt,
      isRecurring: f.isRecurring,
      hasNote: f.hasNote,
      hasLocation: f.hasLocation,
      searchQuery: f.searchQuery,
      sortBy: f.sortBy.name,
    );
  }

  /// Loads the first page. With [keepDepth] (used after a write) it reloads
  /// at least as many rows as are already shown, so the list keeps its length.
  Future<void> fetchInitial({bool keepDepth = false}) async {
    final requestId = ++_requestId;
    state = state.copyWith(isLoading: true);
    try {
      final dateRange = state.filter.effectiveDateRange;
      final limit = keepDepth
          ? math.max(_pageSize, state.transactions.length)
          : _pageSize;

      final results = await Future.wait([
        _page(limit: limit),
        _repository.getFilteredSummary(
          type: state.filter.type,
          categoryIds: state.filter.categoryIds,
          tagIds: state.filter.tagIds,
          accountIds: state.filter.accountIds,
          paymentMethods: state.filter.paymentMethods,
          startDate: dateRange?.start,
          endDate: dateRange?.end,
          minAmount: state.filter.minAmount,
          maxAmount: state.filter.maxAmount,
          hasReceipt: state.filter.hasReceipt,
          isRecurring: state.filter.isRecurring,
          hasNote: state.filter.hasNote,
          hasLocation: state.filter.hasLocation,
          searchQuery: state.filter.searchQuery,
        ),
      ]);

      if (requestId != _requestId || !mounted) return;
      final txs = results[0] as List<TransactionModel>;
      final summary =
          results[1] as ({int count, double totalExpense, double totalIncome});

      state = state.copyWith(
        transactions: txs,
        totalCount: summary.count,
        totalExpense: summary.totalExpense,
        totalIncome: summary.totalIncome,
        isLoading: false,
        hasMore: txs.length >= limit,
      );
    } catch (e, st) {
      await AppLogger.error(
        'fetchInitial failed',
        error: e,
        stackTrace: st,
        category: LogCategory.transactions,
      );
      if (requestId == _requestId && mounted) {
        state = state.copyWith(isLoading: false);
      }
    }
  }

  Future<void> fetchMore() async {
    if (state.isLoading ||
        _fetchingMore ||
        !state.hasMore ||
        state.transactions.isEmpty) {
      return;
    }
    _fetchingMore = true;
    final requestId = _requestId;

    try {
      final newTxs = await _page(
        limit: _pageSize,
        after: state.transactions.last,
      );

      if (requestId != _requestId || !mounted) return;
      state = state.copyWith(
        transactions: [...state.transactions, ...newTxs],
        hasMore: newTxs.length >= _pageSize,
      );
    } catch (e, st) {
      await AppLogger.error(
        'fetchMore failed',
        error: e,
        stackTrace: st,
        category: LogCategory.transactions,
      );
    } finally {
      _fetchingMore = false;
    }
  }

  void setSearchQuery(String? query) {
    state = state.copyWith(
      filter: state.filter.copyWith(
        searchQuery: query,
        clearSearch: query == null || query.trim().isEmpty,
      ),
    );
    fetchInitial();
  }

  void setFilter(TransactionFilter filter) {
    state = state.copyWith(filter: filter);
    fetchInitial();
  }

  void updateFilter(TransactionFilter Function(TransactionFilter) updateFn) {
    state = state.copyWith(filter: updateFn(state.filter));
    fetchInitial();
  }

  void setFilters({
    String? type,
    String? categoryId,
    String? accountId,
    String? paymentMethod,
    DateTimeRange? dateRange,
  }) {
    state = state.copyWith(
      filter: state.filter.copyWith(
        type: type,
        clearType: type == null,
        categoryIds: categoryId != null ? [categoryId] : const [],
        accountIds: accountId != null ? [accountId] : const [],
        paymentMethods: paymentMethod != null ? [paymentMethod] : const [],
        customDateRange: dateRange,
        clearCustomDateRange: dateRange == null,
      ),
    );
    fetchInitial();
  }

  void clearFilters() {
    state = state.copyWith(filter: const TransactionFilter());
    fetchInitial();
  }

  /// Refreshes what depends on transactions. [id] limits the detail refresh to
  /// the changed transaction; tags and receipts are reloaded only when
  /// [tagsOrReceiptsChanged]. Returns the budgets, already reloaded, so the
  /// budget alert check does not query them again.
  Future<List<BudgetModel>> _refreshDependents({
    String? id,
    DateTime? txDate,
    bool tagsOrReceiptsChanged = false,
    bool affectBudget = true,
  }) async {
    _ref.read(accountListProvider.notifier).loadAccounts();
    _ref.invalidate(recentTransactionsProvider);
    _ref.invalidate(recentlyDeletedTransactionsProvider);
    if (id == null) {
      _ref.invalidate(transactionDetailProvider);
    } else {
      _ref.invalidate(transactionDetailProvider(id));
    }

    final now = DateTime.now();
    final isCurrentMonth =
        txDate == null ||
        (txDate.year == now.year && txDate.month == now.month);
    if (isCurrentMonth) {
      _ref.invalidate(homeMonthSummaryProvider);
    }

    _ref.invalidate(homeInsightsProvider);
    _ref.invalidate(analyticsSummaryProvider);
    _ref.invalidate(spendingTrendProvider);
    _ref.invalidate(suggestedBudgetLimitProvider);

    if (tagsOrReceiptsChanged) {
      _ref.invalidate(tagsListProvider);
      _ref.invalidate(receiptGalleryProvider);
    }

    if (affectBudget) {
      _ref.invalidate(budgetHistoryProvider);
      final budgets = _ref.read(budgetListProvider.notifier);
      await budgets.loadBudgets();
      return _ref.read(budgetListProvider).valueOrNull ?? const [];
    }

    return _ref.read(budgetListProvider).valueOrNull ?? const [];
  }

  Future<void> reloadAll() async {
    await fetchInitial(keepDepth: true);
    await _refreshDependents(tagsOrReceiptsChanged: true);
  }

  /// Defense-in-depth guard so an invalid/over-cap amount can never be saved
  /// even if a field is bypassed (e.g. SMS prefill or a future caller). The UI
  /// already validates; this is the single save-boundary backstop.
  void _assertValidAmount(double amount) {
    if (amount.isNaN ||
        amount.isInfinite ||
        amount <= 0 ||
        amount > kMaxAmount) {
      throw ArgumentError.value(amount, 'amount', 'Invalid transaction amount');
    }
  }

  /// Runs a transaction write; logs (without any transaction data) and
  /// rethrows if it fails, so the caller still sees the error.
  Future<void> _logFailure(String action, Future<void> Function() run) async {
    try {
      await run();
    } catch (e, st) {
      await AppLogger.error(
        'Transaction $action failed',
        category: LogCategory.transactions,
        error: e,
        stackTrace: st,
      );
      rethrow;
    }
  }

  Future<void> createTransaction(TransactionModel tx) async {
    await _logFailure('create', () async {
      _assertValidAmount(tx.amount);
      await _repository.createTransaction(tx);
    });
    await fetchInitial(keepDepth: true);
    final hasTagsOrReceipts = tx.tags.isNotEmpty || tx.receipts.isNotEmpty;
    final budgets = await _refreshDependents(
      txDate: tx.date,
      tagsOrReceiptsChanged: hasTagsOrReceipts,
      affectBudget: tx.isExpense,
    );
    if (tx.isExpense) unawaited(BudgetAlertService.evaluate(budgets: budgets));
  }

  Future<void> updateTransaction(TransactionModel tx) async {
    await _logFailure('update', () async {
      _assertValidAmount(tx.amount);
      await _repository.updateTransaction(tx);
    });
    await fetchInitial(keepDepth: true);
    // An edit can remove the last tag or receipt, move a transaction into or
    // out of the current month, or change expense to income. Refresh all
    // dependent summaries so the previous state is cleared as well.
    final budgets = await _refreshDependents(
      id: tx.id,
      tagsOrReceiptsChanged: true,
    );
    if (tx.isExpense) unawaited(BudgetAlertService.evaluate(budgets: budgets));
  }

  Future<void> softDeleteTransaction(String id) async {
    state = state.copyWith(
      transactions: state.transactions.where((t) => t.id != id).toList(),
    );
    try {
      await _logFailure('delete', () => _repository.softDeleteTransaction(id));
    } catch (_) {
      await fetchInitial(keepDepth: true);
      rethrow;
    }
    await fetchInitial(keepDepth: true);
    await _refreshDependents(id: id);
  }

  Future<void> restoreTransaction(String id) async {
    await _logFailure('restore', () => _repository.restoreTransaction(id));
    await fetchInitial(keepDepth: true);
    await _refreshDependents(id: id);
  }

  Future<void> permanentlyDeleteTransaction(String id) async {
    await _logFailure(
      'permanent delete',
      () => _repository.permanentlyDeleteTransaction(id),
    );
    _ref.invalidate(recentlyDeletedTransactionsProvider);
  }
}

final transactionListProvider =
    StateNotifierProvider<TransactionListNotifier, TransactionState>((ref) {
      final repo = ref.watch(transactionRepositoryProvider);
      return TransactionListNotifier(repo, ref);
    });

final transactionDetailProvider = FutureProvider.autoDispose
    .family<TransactionModel?, String>((ref, id) async {
      final repo = ref.watch(transactionRepositoryProvider);
      return await repo.getTransactionById(id);
    });

final recentTransactionsProvider = FutureProvider<List<TransactionModel>>((
  ref,
) async {
  final repo = ref.watch(transactionRepositoryProvider);
  return await repo.getTransactionsPaged(limit: 5, offset: 0);
});

final recentlyDeletedTransactionsProvider =
    FutureProvider<List<TransactionModel>>((ref) async {
      final repo = ref.watch(transactionRepositoryProvider);
      return await repo.getSoftDeletedTransactions();
    });
