import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../data/models/tiffin_models.dart';
import '../../data/repositories/tiffin_repository.dart';
import '../../domain/tiffin/bulk_skip_planner.dart';
import '../../domain/tiffin/ledger.dart';
import '../../domain/tiffin/month_view.dart';
import '../../domain/tiffin/tiffin_dates.dart';
import '../../domain/tiffin/tiffin_types.dart';
import '../../domain/tiffin/validators.dart';

final tiffinRepositoryProvider = Provider((ref) => TiffinRepository());

/// Everything the Tiffin screen shows for one month and one selected date.
class TiffinState {
  const TiffinState({
    required this.config,
    required this.month,
    required this.selectedDate,
    required this.days,
    required this.stats,
    required this.summary,
    this.errorMessage,
  });

  /// Null until a provider is set up (empty state).
  final TiffinConfig? config;

  /// 'YYYY-MM'.
  final String month;

  /// 'YYYY-MM-DD'; starts as today.
  final String selectedDate;
  final Map<String, List<DayMeal>> days;
  final MonthStats stats;

  /// Summary of the period covering [selectedDate]; null when none covers it.
  final PeriodSummary? summary;

  /// Message of the last failed action; cleared by the next successful one.
  final String? errorMessage;

  TiffinState copyWith({
    TiffinConfig? config,
    String? month,
    String? selectedDate,
    Map<String, List<DayMeal>>? days,
    MonthStats? stats,
    PeriodSummary? summary,
    bool clearSummary = false,
    String? errorMessage,
    bool clearError = false,
  }) => TiffinState(
    config: config ?? this.config,
    month: month ?? this.month,
    selectedDate: selectedDate ?? this.selectedDate,
    days: days ?? this.days,
    stats: stats ?? this.stats,
    summary: clearSummary ? null : (summary ?? this.summary),
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

class TiffinNotifier extends StateNotifier<AsyncValue<TiffinState>> {
  TiffinNotifier(this._repository) : super(const AsyncValue.loading()) {
    final today = isoDate(DateTime.now());
    _month = today.substring(0, 7);
    _selected = today;
    reload();
  }

  final TiffinRepository _repository;
  late String _month;
  late String _selected;
  MonthSnapshot? _snapshot;

  static String _messageOf(Object e) => e is TiffinException
      ? e.message
      : 'Something went wrong. Please try again.';

  TiffinState _build(MonthSnapshot snap) {
    final config = snap.config;
    final days = config == null
        ? const <String, List<DayMeal>>{}
        : buildMonth(_month, config.versions, snap.entries);
    final period = config?.periods
        .where(
          (p) =>
              p.start.compareTo(_selected) <= 0 &&
              p.end.compareTo(_selected) >= 0,
        )
        .firstOrNull;
    PeriodSummary? summary;
    if (period != null) {
      final counts = snap.statusCounts[period.id] ?? const <MealStatus, int>{};
      summary = PeriodSummary.from(
        snap.totals[period.id] ?? totalsOf(const []),
        skipped: counts[MealStatus.skipped] ?? 0,
        pending: counts[MealStatus.pending] ?? 0,
      );
    }
    return TiffinState(
      config: config,
      month: _month,
      selectedDate: _selected,
      days: days,
      stats: monthStats(days),
      summary: summary,
    );
  }

  /// Reloads the current month. On failure the previous data stays and the
  /// message is exposed in [TiffinState.errorMessage].
  Future<void> reload() async {
    try {
      final snap = await _repository.loadMonth(_month);
      _snapshot = snap;
      state = AsyncValue.data(_build(snap));
    } catch (e, st) {
      await AppLogger.error(
        'Tiffin reload failed',
        error: e,
        stackTrace: st,
        category: LogCategory.app,
      );
      final prev = state.valueOrNull;
      state = prev == null
          ? AsyncValue.error(e, st)
          : AsyncValue.data(prev.copyWith(errorMessage: _messageOf(e)));
    }
  }

  void selectDate(String date) {
    _selected = date;
    if (!date.startsWith(_month)) {
      // Navigation across a month edge (week strip): load that month.
      _month = date.substring(0, 7);
      reload();
      return;
    }
    final snap = _snapshot;
    if (snap != null) state = AsyncValue.data(_build(snap));
  }

  /// Moves [delta] months; selects today if it is in the new month, else day 1.
  Future<void> changeMonth(int delta) async {
    final y = int.parse(_month.substring(0, 4));
    final m = int.parse(_month.substring(5, 7));
    final target = DateTime(y, m + delta, 1);
    final today = isoDate(DateTime.now());
    _month = isoDate(target).substring(0, 7);
    _selected = today.startsWith(_month) ? today : isoDate(target);
    await reload();
  }

  /// Runs [run], logs after its transaction has ended, then reloads so
  /// statistics and the overview update. Returns null on failure, with the
  /// previous state kept and the message exposed.
  Future<T?> _mutate<T>(String action, Future<T> Function() run) async {
    try {
      final result = await run();
      await AppLogger.info('Tiffin $action', category: LogCategory.app);
      await reload();
      final cur = state.valueOrNull;
      if (cur != null && cur.errorMessage != null) {
        state = AsyncValue.data(cur.copyWith(clearError: true));
      }
      return result;
    } catch (e, st) {
      await AppLogger.error(
        'Tiffin $action failed',
        error: e,
        stackTrace: st,
        category: LogCategory.app,
      );
      final prev = state.valueOrNull;
      if (prev != null) {
        state = AsyncValue.data(prev.copyWith(errorMessage: _messageOf(e)));
      }
      return null;
    }
  }

  Future<bool> _ok(String action, Future<void> Function() run) async =>
      await _mutate(action, () async {
        await run();
        return true;
      }) ??
      false;

  /// Returns false on failure (see [TiffinState.errorMessage]).
  Future<bool> setStatus({
    required String date,
    required String slotKey,
    required MealStatus status,
    int? actualMinutes,
    String? reason,
    bool clearRememberedTime = false,
  }) => _ok(
    'meal status changed',
    () => _repository.setMealStatus(
      date: date,
      slotKey: slotKey,
      status: status,
      actualMinutes: actualMinutes,
      reason: reason,
      clearRememberedTime: clearRememberedTime,
    ),
  );

  Future<bool> setActualTime(String entryId, int minutes) => _ok(
    'meal time changed',
    () => _repository.setActualTime(entryId: entryId, minutes: minutes),
  );

  Future<bool> setReason(String entryId, String? reason) => _ok(
    'meal reason changed',
    () => _repository.setReason(entryId: entryId, reason: reason),
  );

  /// Read-only plan for the Bulk Skip sheet; throws [TiffinException] on bad input.
  Future<BulkPlan> previewBulk({
    required String start,
    required String end,
    required BulkScope scope,
  }) => _repository.previewBulkSkip(start: start, end: end, scope: scope);

  /// Returns the bulk operation id, or null on failure.
  Future<String?> applyBulk({
    required BulkPlan plan,
    required bool overwriteTaken,
    required String start,
    required String end,
    required BulkScope scope,
    String? reason,
  }) => _mutate(
    'bulk skip applied',
    () => _repository.applyBulkSkip(
      plan: plan,
      overwriteTaken: overwriteTaken,
      start: start,
      end: end,
      scope: scope,
      reason: reason,
    ),
  );

  /// Returns the undo result, or null on failure.
  Future<UndoResult?> undoBulk(String bulkId) =>
      _mutate('bulk skip undone', () => _repository.undoBulk(bulkId));

  // ------------------------------------------------------------ Settings saves

  Future<bool> saveProvider({
    required String name,
    required CreditPolicy policy,
  }) => _ok(
    'provider saved',
    () => _repository.saveProvider(name: name, policy: policy),
  );

  /// Returns the new period id, or null on failure.
  Future<String?> createPeriod({
    required String start,
    required String end,
    required int allocation,
  }) => _mutate(
    'period created',
    () => _repository.createPeriod(
      start: start,
      end: end,
      allocation: allocation,
    ),
  );

  Future<bool> updatePeriod(
    String id, {
    String? start,
    String? end,
    int? allocation,
  }) => _ok(
    'period updated',
    () => _repository.updatePeriod(
      id,
      start: start,
      end: end,
      allocation: allocation,
    ),
  );

  Future<bool> deletePeriod(String id) =>
      _ok('period deleted', () => _repository.deletePeriod(id));

  Future<int> countEntriesInPeriod(String id) =>
      _repository.countEntriesInPeriod(id);

  Future<bool> saveSchedule({
    required String effectiveFrom,
    required Map<int, List<SlotInput>> byWeekday,
  }) => _ok(
    'schedule saved',
    () => _repository.saveSchedule(
      effectiveFrom: effectiveFrom,
      byWeekday: byWeekday,
    ),
  );
}

final tiffinProvider =
    StateNotifierProvider<TiffinNotifier, AsyncValue<TiffinState>>((ref) {
      return TiffinNotifier(ref.watch(tiffinRepositoryProvider));
    });

const tiffinHistoryPageSize = 30;

/// Filtered, paged meal history plus the bulk skip operations list.
class HistoryState {
  const HistoryState({
    this.filter = const HistoryFilter(),
    this.entries = const [],
    this.hasMore = true,
    this.loadingMore = false,
    this.bulkOperations = const [],
    this.errorMessage,
  });

  final HistoryFilter filter;

  /// Newest first; grows by one page per [TiffinHistoryNotifier.loadMore].
  final List<MealEntry> entries;
  final bool hasMore;
  final bool loadingMore;

  /// Bulk skip operations, newest first.
  final List<TiffinBulkRow> bulkOperations;
  final String? errorMessage;

  HistoryState copyWith({
    HistoryFilter? filter,
    List<MealEntry>? entries,
    bool? hasMore,
    bool? loadingMore,
    List<TiffinBulkRow>? bulkOperations,
    String? errorMessage,
    bool clearError = false,
  }) => HistoryState(
    filter: filter ?? this.filter,
    entries: entries ?? this.entries,
    hasMore: hasMore ?? this.hasMore,
    loadingMore: loadingMore ?? this.loadingMore,
    bulkOperations: bulkOperations ?? this.bulkOperations,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

class TiffinHistoryNotifier extends StateNotifier<AsyncValue<HistoryState>> {
  /// [reloadTiffin] refreshes the main Tiffin state after an undo.
  TiffinHistoryNotifier(this._repository, this._reloadTiffin)
    : super(const AsyncValue.loading()) {
    reload();
  }

  final TiffinRepository _repository;
  final Future<void> Function() _reloadTiffin;
  HistoryFilter _filter = const HistoryFilter();

  static String _messageOf(Object e) => e is TiffinException
      ? e.message
      : 'Something went wrong. Please try again.';

  /// Reloads the first page and the bulk operations under the current filter.
  Future<void> reload() async {
    final filter = _filter;
    try {
      final page = await _repository.historyPage(
        filter: filter,
        limit: tiffinHistoryPageSize,
      );
      final bulk = await _repository.bulkOperations();
      if (!mounted || filter != _filter) return;
      state = AsyncValue.data(
        HistoryState(
          filter: filter,
          entries: page,
          hasMore: page.length == tiffinHistoryPageSize,
          bulkOperations: bulk,
        ),
      );
    } catch (e, st) {
      await AppLogger.error(
        'Tiffin history load failed',
        error: e,
        stackTrace: st,
        category: LogCategory.app,
      );
      if (!mounted) return;
      final prev = state.valueOrNull;
      state = prev == null
          ? AsyncValue.error(e, st)
          : AsyncValue.data(prev.copyWith(errorMessage: _messageOf(e)));
    }
  }

  /// Replaces the filters and reloads from the first page.
  Future<void> setFilter(HistoryFilter filter) {
    _filter = filter;
    return reload();
  }

  Future<void> clearFilters() => setFilter(const HistoryFilter());

  /// Appends the next page; does nothing while loading or at the end.
  Future<void> loadMore() async {
    final cur = state.valueOrNull;
    if (cur == null || cur.loadingMore || !cur.hasMore) return;
    final filter = _filter;
    state = AsyncValue.data(cur.copyWith(loadingMore: true));
    try {
      final page = await _repository.historyPage(
        filter: filter,
        limit: tiffinHistoryPageSize,
        after: cur.entries.isEmpty ? null : cur.entries.last,
      );
      if (!mounted || filter != _filter) return;
      state = AsyncValue.data(
        cur.copyWith(
          entries: [...cur.entries, ...page],
          hasMore: page.length == tiffinHistoryPageSize,
          loadingMore: false,
          clearError: true,
        ),
      );
    } catch (e, st) {
      await AppLogger.error(
        'Tiffin history page failed',
        error: e,
        stackTrace: st,
        category: LogCategory.app,
      );
      if (!mounted) return;
      state = AsyncValue.data(
        cur.copyWith(loadingMore: false, errorMessage: _messageOf(e)),
      );
    }
  }

  /// Undoes a bulk skip, then reloads history and the Tiffin state. Returns
  /// the undo result, or null on failure (see [HistoryState.errorMessage]).
  Future<UndoResult?> undoBulk(String bulkId) async {
    try {
      final result = await _repository.undoBulk(bulkId);
      await AppLogger.info(
        'Tiffin bulk skip undone',
        category: LogCategory.app,
      );
      await _reloadTiffin();
      await reload();
      return result;
    } catch (e, st) {
      await AppLogger.error(
        'Tiffin bulk skip undo failed',
        error: e,
        stackTrace: st,
        category: LogCategory.app,
      );
      final prev = state.valueOrNull;
      if (mounted && prev != null) {
        state = AsyncValue.data(prev.copyWith(errorMessage: _messageOf(e)));
      }
      return null;
    }
  }
}

final tiffinHistoryProvider =
    StateNotifierProvider<TiffinHistoryNotifier, AsyncValue<HistoryState>>((
      ref,
    ) {
      return TiffinHistoryNotifier(
        ref.watch(tiffinRepositoryProvider),
        () => ref.read(tiffinProvider.notifier).reload(),
      );
    });
