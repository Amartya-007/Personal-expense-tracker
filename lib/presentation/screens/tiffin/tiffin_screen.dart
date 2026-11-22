import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/navigation/app_routes.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../providers/tiffin_providers.dart';
import '../../widgets/app_card.dart';
import '../../widgets/async_section.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/section_header.dart';
import 'bulk_skip_sheet.dart';
import 'day_detail_sheet.dart';
import 'tiffin_calendar.dart';
import 'tiffin_history_screen.dart';
import 'tiffin_settings_screen.dart';
import 'tiffin_stats_row.dart';
import 'tiffin_summary_card.dart';

/// Redesigned Tiffin Tracker overview screen featuring subscription summary,
/// key metrics, interactive calendar, daily meal cards with direct controls,
/// and bulk travel skip management.
class TiffinScreen extends ConsumerWidget {
  const TiffinScreen({super.key});

  static String _label(MealStatus s) =>
      '${s.name[0].toUpperCase()}${s.name.substring(1)}';

  static String _fmtTime(int minutes) {
    final h = minutes ~/ 60, m = minutes % 60;
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
  }

  void _toast(BuildContext context, String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  String _failure(WidgetRef ref) =>
      ref.read(tiffinProvider).valueOrNull?.errorMessage ??
      'Something went wrong. Please try again.';

  Future<void> _quick(
    BuildContext context,
    WidgetRef ref,
    TiffinState s,
    MealStatus status,
  ) async {
    final notifier = ref.read(tiffinProvider.notifier);
    final past = s.selectedDate.compareTo(isoDate(DateTime.now())) < 0;
    for (final m in s.days[s.selectedDate] ?? const <DayMeal>[]) {
      if (m.status == status) continue;
      final ok = await notifier.setStatus(
        date: s.selectedDate,
        slotKey: m.slotKey,
        status: status,
        actualMinutes: status == MealStatus.taken && past
            ? m.scheduledMinutes
            : null,
      );
      if (!ok) {
        if (context.mounted) _toast(context, _failure(ref));
        return;
      }
    }
  }

  Future<void> _setMealStatus(
    BuildContext context,
    WidgetRef ref,
    TiffinState s,
    DayMeal meal,
    MealStatus status,
  ) async {
    final notifier = ref.read(tiffinProvider.notifier);
    final past = s.selectedDate.compareTo(isoDate(DateTime.now())) < 0;
    final ok = await notifier.setStatus(
      date: s.selectedDate,
      slotKey: meal.slotKey,
      status: status,
      actualMinutes: status == MealStatus.taken && past
          ? meal.scheduledMinutes
          : null,
    );
    if (!ok && context.mounted) {
      _toast(context, _failure(ref));
    }
  }

  Future<void> _openDay(
    BuildContext context,
    WidgetRef ref,
    TiffinState s,
  ) async {
    final notifier = ref.read(tiffinProvider.notifier);
    final date = s.selectedDate;
    final meals = s.days[date] ?? const <DayMeal>[];
    final snap = await ref.read(tiffinRepositoryProvider).loadMonth(s.month);
    if (!context.mounted) return;
    final actual = {
      for (final e in snap.entries)
        if (e.date == date &&
            e.status == MealStatus.taken &&
            e.actualMinutes != null)
          e.slotKey: e.actualMinutes!,
    };
    await DayDetailSheet.show(
      context,
      date: date,
      today: isoDate(DateTime.now()),
      hasPeriod: s.summary != null,
      meals: meals,
      actualMinutes: actual,
      onStatus: (
        meal,
        status, {
        int? actualMinutes,
        bool clearRememberedTime = false,
      }) async {
        final ok = await notifier.setStatus(
          date: date,
          slotKey: meal.slotKey,
          status: status,
          actualMinutes: actualMinutes,
          clearRememberedTime: clearRememberedTime,
        );
        if (!ok) throw Exception(_failure(ref));
      },
      onActualTime: (meal, minutes) async {
        final id = meal.entryId;
        if (id == null || !await notifier.setActualTime(id, minutes)) {
          throw Exception(_failure(ref));
        }
      },
    );
  }

  Future<void> _bulk(BuildContext context, WidgetRef ref, TiffinState s) {
    final notifier = ref.read(tiffinProvider.notifier);
    final seen = <String>{};
    final slots = <BulkSlot>[
      for (final r in s.config?.slotRows ?? const [])
        if (seen.add(r.slotKey)) (key: r.slotKey, name: r.name),
    ];
    return BulkSkipSheet.show(
      context,
      slots: slots,
      initialStart: s.selectedDate,
      initialEnd: s.selectedDate,
      onPreview: (start, end, scope) =>
          notifier.previewBulk(start: start, end: end, scope: scope),
      onConfirm: ({
        required plan,
        required overwriteTaken,
        required start,
        required end,
        required scope,
        reason,
      }) async {
        final id = await notifier.applyBulk(
          plan: plan,
          overwriteTaken: overwriteTaken,
          start: start,
          end: end,
          scope: scope,
          reason: reason,
        );
        if (id == null) throw Exception(_failure(ref));
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final async = ref.watch(tiffinProvider);
    final notifier = ref.read(tiffinProvider.notifier);
    final bottomInset = MediaQuery.of(context).padding.bottom;

    ref.listen(tiffinProvider, (prev, next) {
      final msg = next.valueOrNull?.errorMessage;
      if (msg != null &&
          msg != prev?.valueOrNull?.errorMessage &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        _toast(context, msg);
      }
    });

    void openSettings() =>
        AppRoutes.push(context, const TiffinSettingsScreen());

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text('Tiffin Tracker', style: AppText.title(p.ink)),
        actions: [
          IconButton(
            key: const ValueKey('tiffin-open-history'),
            tooltip: 'History & Ledger',
            icon: const Icon(Icons.history_rounded),
            onPressed: () =>
                AppRoutes.push(context, const TiffinHistoryScreen()),
          ),
          IconButton(
            key: const ValueKey('tiffin-open-settings'),
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: openSettings,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
            math.max(bottomInset, 16.0) + AppSpacing.xl,
          ),
          child: AsyncSection<TiffinState>(
            value: async,
            skeletonHeight: 160,
            errorLabel: 'Could not load tiffin data',
            onRetry: notifier.reload,
            builder: (s) {
              final config = s.config;
              if (config == null) {
                return AppCard(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: p.primarySoft,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.restaurant_menu_rounded,
                            size: 40,
                            color: p.primary,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        'No tiffin provider yet',
                        textAlign: TextAlign.center,
                        style: AppText.title(p.ink),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Set up your provider, subscription period, and meal schedule to start tracking daily meals.',
                        textAlign: TextAlign.center,
                        style: AppText.body(p.muted),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      PrimaryButton(
                        key: const ValueKey('tiffin-empty-settings'),
                        label: 'Set up tiffin',
                        onPressed: openSettings,
                      ),
                    ],
                  ),
                );
              }

              final period = config.periods
                  .where(
                    (x) =>
                        x.start.compareTo(s.selectedDate) <= 0 &&
                        x.end.compareTo(s.selectedDate) >= 0,
                  )
                  .firstOrNull;
              final meals = s.days[s.selectedDate] ?? const <DayMeal>[];

              String formattedDate;
              try {
                formattedDate = DateFormat('EEEE, d MMMM yyyy')
                    .format(parseIsoDate(s.selectedDate));
              } catch (_) {
                formattedDate = s.selectedDate;
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TiffinSummaryCard(
                    providerName: config.provider.name,
                    summary: s.summary,
                    periodStart: period?.start,
                    periodEnd: period?.end,
                  ),
                  const SizedBox(height: AppSpacing.md),

                  TiffinStatsRow(
                    stats: s.stats,
                    remaining: s.summary?.available ?? 0,
                  ),
                  const SizedBox(height: AppSpacing.md),

                  TiffinCalendar(
                    month: s.month,
                    today: isoDate(DateTime.now()),
                    selectedDate: s.selectedDate,
                    days: s.days,
                    onDateSelected: notifier.selectDate,
                    onMonthChanged: notifier.changeMonth,
                  ),
                  const SizedBox(height: AppSpacing.lg),

                  SectionHeader(
                    title: formattedDate,
                    actionLabel: 'Details',
                    onAction: () => _openDay(context, ref, s),
                  ),
                  const SizedBox(height: AppSpacing.xs),

                  AppCard(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Meals (${meals.length})',
                                style: AppText.bodyStrong(p.ink),
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('tiffin-quick-bulk'),
                              icon: const Icon(
                                Icons.flight_takeoff_rounded,
                                size: 16,
                              ),
                              label: const Text('Bulk skip'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _bulk(context, ref, s),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),

                        if (meals.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.md,
                            ),
                            child: Center(
                              child: Text(
                                'No meals scheduled for this day.',
                                style: AppText.body(p.muted),
                              ),
                            ),
                          )
                        else ...[
                          for (final m in meals) ...[
                            _MealItemCard(
                              meal: m,
                              onStatusChanged: (status) =>
                                  _setMealStatus(context, ref, s, m, status),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                          ],
                          const SizedBox(height: AppSpacing.xs),

                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  key: const ValueKey('tiffin-quick-taken'),
                                  icon: const Icon(
                                    Icons.check_circle_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Mark Taken'),
                                  onPressed: meals.isEmpty || s.summary == null
                                      ? null
                                      : () => _quick(
                                            context,
                                            ref,
                                            s,
                                            MealStatus.taken,
                                          ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const ValueKey('tiffin-quick-skipped'),
                                  icon: const Icon(
                                    Icons.skip_next_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Skip Day'),
                                  onPressed: meals.isEmpty || s.summary == null
                                      ? null
                                      : () => _quick(
                                            context,
                                            ref,
                                            s,
                                            MealStatus.skipped,
                                          ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MealItemCard extends StatelessWidget {
  const _MealItemCard({
    required this.meal,
    required this.onStatusChanged,
  });

  final DayMeal meal;
  final ValueChanged<MealStatus> onStatusChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    final (statusColor, statusBg, statusIcon) = switch (meal.status) {
      MealStatus.taken => (p.income, p.income.withValues(alpha: 0.12), Icons.check_circle_rounded),
      MealStatus.skipped => (p.expense, p.expense.withValues(alpha: 0.12), Icons.skip_next_rounded),
      MealStatus.cancelled => (p.secondary, p.secondary.withValues(alpha: 0.12), Icons.block_rounded),
      MealStatus.pending => (p.muted, p.muted.withValues(alpha: 0.12), Icons.schedule_rounded),
    };

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: p.muted.withValues(alpha: 0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                meal.slotName.toLowerCase().contains('lunch')
                    ? Icons.wb_sunny_rounded
                    : Icons.nights_stay_rounded,
                size: 20,
                color: p.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  meal.slotName,
                  style: AppText.bodyStrong(p.ink),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(statusIcon, size: 14, color: statusColor),
                    const SizedBox(width: 4),
                    Text(
                      TiffinScreen._label(meal.status),
                      style: AppText.caption(statusColor).copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Scheduled: ${TiffinScreen._fmtTime(meal.scheduledMinutes)}',
            style: AppText.caption(p.muted),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              for (final s in MealStatus.values)
                ChoiceChip(
                  key: ValueKey('tiffin-meal-${meal.slotKey}-${s.name}'),
                  label: Text(
                    TiffinScreen._label(s),
                    style: TextStyle(
                      fontSize: 12,
                      color: meal.status == s ? p.onPrimary : p.ink,
                      fontWeight:
                          meal.status == s ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  selected: meal.status == s,
                  selectedColor: p.primary,
                  backgroundColor: p.surface2,
                  checkmarkColor: p.onPrimary,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (selected) {
                    if (selected) onStatusChanged(s);
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
