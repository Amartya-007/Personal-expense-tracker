import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/navigation/app_routes.dart';
import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../providers/tiffin_providers.dart';
import '../../widgets/async_section.dart';
import 'bulk_skip_sheet.dart';
import 'day_detail_sheet.dart';
import 'tiffin_calendar.dart';
import 'tiffin_design.dart';
import 'tiffin_history_screen.dart';
import 'tiffin_meal_card.dart';
import 'tiffin_settings_screen.dart';
import 'tiffin_stats_row.dart';
import 'tiffin_summary_card.dart';
import 'tiffin_week_strip.dart';

/// Tiffin home. Order follows the questions a user asks: how many credits are
/// left, what meals do I have on the selected day, what is coming this week.
class TiffinScreen extends ConsumerWidget {
  const TiffinScreen({super.key});

  void _toast(
    BuildContext context,
    String msg, {
    String? actionLabel,
    VoidCallback? onAction,
  }) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: Duration(seconds: onAction == null ? 4 : 6),
        action: onAction == null
            ? null
            : SnackBarAction(label: actionLabel ?? 'Undo', onPressed: onAction),
      ),
    );

  String _failure(WidgetRef ref) =>
      ref.read(tiffinProvider).valueOrNull?.errorMessage ??
      'Something went wrong. Please try again.';

  Future<void> _setMealStatus(
    BuildContext context,
    WidgetRef ref,
    TiffinState s,
    DayMeal meal,
    MealStatus status,
  ) async {
    final notifier = ref.read(tiffinProvider.notifier);
    if (status == meal.status) return;
    final today = isoDate(DateTime.now());
    if (status == MealStatus.taken && s.selectedDate.compareTo(today) > 0) {
      _toast(context, 'Future meals cannot be marked Taken.');
      return;
    }
    int? minutes;
    if (status == MealStatus.taken && s.selectedDate.compareTo(today) < 0) {
      final time = await showTimePicker(
        context: context,
        helpText: 'When did you have ${meal.slotName}?',
        initialTime: TimeOfDay(
          hour: meal.scheduledMinutes ~/ 60,
          minute: meal.scheduledMinutes % 60,
        ),
      );
      if (time == null || !context.mounted) return;
      minutes = time.hour * 60 + time.minute;
    }
    final previous = meal.status;
    final ok = await notifier.setStatus(
      date: s.selectedDate,
      slotKey: meal.slotKey,
      status: status,
      actualMinutes: minutes,
    );
    if (!context.mounted) return;
    if (!ok) {
      _toast(context, _failure(ref));
      return;
    }
    // Going back from Taken needs a time again, so Undo is offered only for
    // changes that can be reversed with one call.
    final message = '${meal.slotName} marked ${status.label.toLowerCase()}';
    if (previous == MealStatus.taken) {
      _toast(context, message);
    } else {
      _toast(
        context,
        message,
        onAction: () => notifier.setStatus(
          date: s.selectedDate,
          slotKey: meal.slotKey,
          status: previous,
        ),
      );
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
      onStatus:
          (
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
    final messenger = ScaffoldMessenger.of(context);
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
      onConfirm:
          ({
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
            final n =
                plan.affected -
                (overwriteTaken ? 0 : plan.takenToOverwrite.length);
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text('$n meal${n == 1 ? '' : 's'} skipped'),
                  duration: const Duration(seconds: 8),
                  action: SnackBarAction(
                    label: 'Undo',
                    onPressed: () async {
                      final r = await notifier.undoBulk(id);
                      if (r == null) {
                        messenger.showSnackBar(
                          SnackBar(content: Text(_failure(ref))),
                        );
                      }
                    },
                  ),
                ),
              );
          },
    );
  }

  /// Full calendar in a sheet. Picking a date closes it and updates the
  /// meals on the home screen, so the user lands exactly where they chose.
  Future<void> _openMonth(BuildContext context, WidgetRef ref) async {
    final choice = await showTiffinSheet<String>(
      context,
      title: 'Calendar',
      bodyBuilder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final s = ref.watch(tiffinProvider).valueOrNull;
          if (s == null) return const SizedBox(height: 120);
          final n = ref.read(tiffinProvider.notifier);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TiffinCalendar(
                month: s.month,
                today: isoDate(DateTime.now()),
                selectedDate: s.selectedDate,
                days: s.days,
                onDateSelected: (d) {
                  n.selectDate(d);
                  Navigator.of(ctx).pop();
                },
                onMonthChanged: n.changeMonth,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  for (final st in MealStatus.values)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(st.icon, size: 16, color: st.color(ctx.palette)),
                        const SizedBox(width: 6),
                        Text(
                          st.label,
                          style: TextStyle(
                            color: ctx.palette.muted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          );
        },
      ),
      footerBuilder: (ctx) => OutlinedButton.icon(
        key: const ValueKey('tiffin-month-bulk'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(TiffinTokens.minTap),
        ),
        icon: const Icon(Icons.flight_takeoff_rounded, size: 18),
        label: const Text('Skip several days'),
        onPressed: () => Navigator.of(ctx).pop('bulk'),
      ),
    );
    if (choice == 'bulk' && context.mounted) {
      final s = ref.read(tiffinProvider).valueOrNull;
      if (s != null) await _bulk(context, ref, s);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final async = ref.watch(tiffinProvider);
    final notifier = ref.read(tiffinProvider.notifier);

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
    void openHistory() => AppRoutes.push(context, const TiffinHistoryScreen());

    final providerName = async.valueOrNull?.config?.provider.name;

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: TiffinTokens.page,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Tiffin',
              style: TextStyle(
                color: p.ink,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (providerName != null)
              Text(
                providerName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 13),
              ),
          ],
        ),
        toolbarHeight: 64,
        actions: [
          IconButton(
            key: const ValueKey('tiffin-open-history'),
            tooltip: 'History and ledger',
            icon: const Icon(Icons.history_rounded),
            onPressed: openHistory,
          ),
          IconButton(
            key: const ValueKey('tiffin-open-settings'),
            tooltip: 'Tiffin settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: openSettings,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: TiffinTokens.maxWidth),
            child: SingleChildScrollView(
              key: const PageStorageKey('tiffin-home-scroll'),
              padding: const EdgeInsets.fromLTRB(
                TiffinTokens.page,
                8,
                TiffinTokens.page,
                32,
              ),
              child: AsyncSection<TiffinState>(
                value: async,
                skeletonHeight: 160,
                errorLabel: 'Could not load tiffin data',
                onRetry: notifier.reload,
                builder: (s) {
                  final config = s.config;
                  if (config == null) {
                    return _EmptyState(onSetup: openSettings);
                  }
                  return _Home(
                    state: s,
                    onSelect: notifier.selectDate,
                    onStatus: (meal, status) =>
                        _setMealStatus(context, ref, s, meal, status),
                    onDetails: () => _openDay(context, ref, s),
                    onBulk: () => _bulk(context, ref, s),
                    onMonth: () => _openMonth(context, ref),
                    onSettings: openSettings,
                    onHistory: openHistory,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onSetup});
  final VoidCallback onSetup;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: tiffinSurface(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.restaurant_menu_rounded, size: 32, color: p.primary),
          const SizedBox(height: 16),
          Text(
            'No tiffin provider yet',
            style: TextStyle(
              color: p.ink,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Add your provider, subscription dates and weekly meals to start tracking.',
            style: TextStyle(color: p.muted, fontSize: 15, height: 1.4),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('tiffin-empty-settings'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: onSetup,
            child: const Text('Set up tiffin'),
          ),
        ],
      ),
    );
  }
}

class _Home extends StatelessWidget {
  const _Home({
    required this.state,
    required this.onSelect,
    required this.onStatus,
    required this.onDetails,
    required this.onBulk,
    required this.onMonth,
    required this.onSettings,
    required this.onHistory,
  });

  final TiffinState state;
  final ValueChanged<String> onSelect;
  final Future<void> Function(DayMeal, MealStatus) onStatus;
  final VoidCallback onDetails, onBulk, onMonth, onSettings, onHistory;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = state;
    final config = s.config!;
    final today = isoDate(DateTime.now());
    final period = config.periods
        .where(
          (x) =>
              x.start.compareTo(s.selectedDate) <= 0 &&
              x.end.compareTo(s.selectedDate) >= 0,
        )
        .firstOrNull;
    final meals = s.days[s.selectedDate] ?? const <DayMeal>[];

    String formatted;
    try {
      formatted = DateFormat('EEE, d MMM').format(parseIsoDate(s.selectedDate));
    } catch (_) {
      formatted = s.selectedDate;
    }
    final isToday = s.selectedDate == today;
    final active = meals.where((m) => m.status != MealStatus.cancelled);
    final doneCount = active
        .where(
          (m) => m.status == MealStatus.taken || m.status == MealStatus.skipped,
        )
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TiffinSummaryCard(
          providerName: config.provider.name,
          summary: s.summary,
          periodStart: period?.start,
          periodEnd: period?.end,
        ),
        const SizedBox(height: TiffinTokens.section),
        TiffinWeekStrip(
          selectedDate: s.selectedDate,
          today: today,
          days: s.days,
          onSelect: onSelect,
          onOpenMonth: onMonth,
        ),
        const SizedBox(height: TiffinTokens.section),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  isToday ? 'Today · $formatted' : formatted,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            if (!isToday)
              TextButton(
                key: const ValueKey('tiffin-go-today'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, TiffinTokens.minTap),
                ),
                onPressed: () => onSelect(today),
                child: const Text('Today'),
              ),
            TextButton(
              key: const ValueKey('tiffin-day-details'),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, TiffinTokens.minTap),
              ),
              onPressed: onDetails,
              child: const Text('Details'),
            ),
          ],
        ),
        if (active.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '$doneCount of ${active.length} done',
              style: TextStyle(color: p.muted, fontSize: 13),
            ),
          ),
        AnimatedSize(
          duration: tiffinMotion(context, const Duration(milliseconds: 220)),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: tiffinMotion(context, const Duration(milliseconds: 220)),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, if (current != null) current],
            ),
            child: Column(
              key: ValueKey(s.selectedDate),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (s.summary == null)
                  _Notice(
                    icon: Icons.event_busy_rounded,
                    text: 'No subscription covers this date.',
                    action: 'Manage subscription',
                    onAction: onSettings,
                  ),
                if (meals.isEmpty)
                  _Notice(
                    icon: Icons.restaurant_menu_rounded,
                    text: 'No meals scheduled for this day.',
                    action: 'Edit weekly schedule',
                    onAction: onSettings,
                  ),
                for (final meal in meals) ...[
                  TiffinMealCard(
                    key: ValueKey('${s.selectedDate}-${meal.slotKey}'),
                    meal: meal,
                    enabled: s.summary != null,
                    onStatusChanged: (status) => onStatus(meal, status),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('tiffin-quick-bulk'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
          onPressed: onBulk,
          icon: const Icon(Icons.flight_takeoff_rounded, size: 20),
          label: const Text('Skip several days'),
        ),
        const SizedBox(height: TiffinTokens.section),
        _Expander(
          title: 'This month in numbers',
          child: TiffinStatsRow(
            stats: s.stats,
            remaining: s.summary?.available ?? 0,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          decoration: tiffinSurface(p),
          child: Column(
            children: [
              _LinkRow(
                key: const ValueKey('tiffin-link-history'),
                icon: Icons.history_rounded,
                label: 'History and ledger',
                onTap: onHistory,
              ),
              Divider(height: 1, indent: 52, color: tiffinHairline(p)),
              _LinkRow(
                key: const ValueKey('tiffin-link-settings'),
                icon: Icons.tune_rounded,
                label: 'Subscription and weekly schedule',
                onTap: onSettings,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.text,
    required this.action,
    required this.onAction,
  });
  final IconData icon;
  final String text, action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      decoration: tiffinSurface(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: p.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Text(text, style: TextStyle(color: p.ink, fontSize: 15)),
              ),
            ],
          ),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, TiffinTokens.minTap),
              padding: const EdgeInsets.only(left: 32, right: 8),
            ),
            onPressed: onAction,
            child: Text(action),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(TiffinTokens.rSurface),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(icon, size: 20, color: p.muted),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: p.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Collapsible section with a visible label and an animated chevron.
class _Expander extends StatefulWidget {
  const _Expander({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  State<_Expander> createState() => _ExpanderState();
}

class _ExpanderState extends State<_Expander> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final motion = tiffinMotion(context, const Duration(milliseconds: 220));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            borderRadius: BorderRadius.circular(TiffinTokens.rControl),
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: TiffinTokens.minTap),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(
                        color: p.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: motion,
                    child: Icon(Icons.expand_more_rounded, color: p.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: motion,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: widget.child,
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
