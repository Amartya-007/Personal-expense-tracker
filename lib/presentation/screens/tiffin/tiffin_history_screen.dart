import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../providers/tiffin_providers.dart';
import '../../widgets/async_section.dart';
import 'day_detail_sheet.dart';
import 'tiffin_history_widgets.dart';

/// Tiffin history: filtered, paged meals and bulk skip operations.
class TiffinHistoryScreen extends ConsumerWidget {
  const TiffinHistoryScreen({super.key});

  void _toast(BuildContext context, String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _undo(BuildContext context, WidgetRef ref, String id) async {
    final result = await ref.read(tiffinHistoryProvider.notifier).undoBulk(id);
    if (!context.mounted) return;
    if (result == null) {
      _toast(
        context,
        ref.read(tiffinHistoryProvider).valueOrNull?.errorMessage ??
            'Could not undo the bulk skip.',
      );
      return;
    }
    _toast(
      context,
      '${result.restored} restored, ${result.leftUnchanged} '
      '${result.leftUnchanged == 1 ? 'entry' : 'entries'} left unchanged.',
    );
  }

  Future<void> _openDay(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final date = entry.date;
    final month = date.substring(0, 7);
    final tiffin = ref.read(tiffinProvider.notifier);
    final history = ref.read(tiffinHistoryProvider.notifier);
    // The entry's month may not be the one Tiffin has loaded, so load it directly.
    final snap = await ref.read(tiffinRepositoryProvider).loadMonth(month);
    final config = snap.config;
    if (config == null || !context.mounted) return;
    final meals = buildMonth(month, config.versions, snap.entries)[date] ?? [];
    final actual = {
      for (final e in snap.entries)
        if (e.date == date &&
            e.status == MealStatus.taken &&
            e.actualMinutes != null)
          e.slotKey: e.actualMinutes!,
    };
    final hasPeriod = config.periods.any(
      (p) => p.start.compareTo(date) <= 0 && p.end.compareTo(date) >= 0,
    );

    String failure() =>
        ref.read(tiffinProvider).valueOrNull?.errorMessage ??
        'Something went wrong. Please try again.';

    await DayDetailSheet.show(
      context,
      date: date,
      today: isoDate(DateTime.now()),
      hasPeriod: hasPeriod,
      meals: meals,
      actualMinutes: actual,
      onStatus:
          (
            meal,
            status, {
            int? actualMinutes,
            bool clearRememberedTime = false,
          }) async {
            final ok = await tiffin.setStatus(
              date: date,
              slotKey: meal.slotKey,
              status: status,
              actualMinutes: actualMinutes,
              clearRememberedTime: clearRememberedTime,
            );
            if (!ok) throw Exception(failure());
            await history.reload();
          },
      onActualTime: (meal, minutes) async {
        final id = meal.entryId;
        if (id == null || !await tiffin.setActualTime(id, minutes)) {
          throw Exception(failure());
        }
        await history.reload();
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final history = ref.watch(tiffinHistoryProvider);
    final config = ref.watch(tiffinProvider).valueOrNull?.config;
    final notifier = ref.read(tiffinHistoryProvider.notifier);
    final slotOptions = <String, String>{
      for (final s in config?.slotRows ?? const []) s.slotKey: s.name,
    };

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        title: Text('Tiffin history', style: AppText.title(p.ink)),
      ),
      body: AsyncSection<HistoryState>(
        value: history,
        skeletonHeight: 160,
        errorLabel: 'Could not load history',
        onRetry: notifier.reload,
        builder: (h) => TiffinHistoryList(
          entries: h.entries,
          bulkOperations: h.bulkOperations,
          filter: h.filter,
          slotOptions: slotOptions,
          hasMore: h.hasMore,
          isLoadingMore: h.loadingMore,
          onFilterChanged: notifier.setFilter,
          onClearFilters: notifier.clearFilters,
          onLoadMore: notifier.loadMore,
          onUndo: (id) => _undo(context, ref, id),
          onEntryTap: (e) => _openDay(context, ref, e),
        ),
      ),
    );
  }
}
