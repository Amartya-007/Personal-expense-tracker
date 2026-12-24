import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../../../domain/tiffin/tiffin_dates.dart';

import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import 'tiffin_design.dart';

typedef TiffinStatusCallback = Future<void> Function(
  DayMeal meal,
  MealStatus status, {
  int? actualMinutes,
  bool clearRememberedTime,
});

typedef TiffinTimeCallback = Future<void> Function(DayMeal meal, int minutes);

const _futureTakenMessage = 'Future meals cannot be marked Taken.';

String _fmt(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

String earlyLateLabel(int delta) {
  if (delta == 0) return 'On time';
  final a = delta.abs();
  final span = a >= 60
      ? '${a ~/ 60} h${a % 60 == 0 ? '' : ' ${a % 60} min'}'
      : '$a min';
  return '$span ${delta < 0 ? 'early' : 'late'}';
}

class DayDetailSheet {
  DayDetailSheet._();

  static Future<void> show(
    BuildContext context, {
    required String date,
    required String today,
    required bool hasPeriod,
    required List<DayMeal> meals,
    Map<String, int> actualMinutes = const {},
    required TiffinStatusCallback onStatus,
    required TiffinTimeCallback onActualTime,
  }) {
    return showTiffinSheet<void>(
      context,
      title: DateFormat('EEE, d MMM').format(parseIsoDate(date)),
      selfScrolling: true,
      bodyBuilder: (_) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: TiffinTokens.page),
        child: DayDetailContent(
          date: date,
          today: today,
          hasPeriod: hasPeriod,
          meals: meals,
          actualMinutes: actualMinutes,
          onStatus: onStatus,
          onActualTime: onActualTime,
        ),
      ),
    );
  }
}

class DayDetailContent extends StatefulWidget {
  const DayDetailContent({
    super.key,
    required this.date,
    required this.today,
    required this.hasPeriod,
    required this.meals,
    this.actualMinutes = const {},
    required this.onStatus,
    required this.onActualTime,
  });

  final String date, today;
  final bool hasPeriod;
  final List<DayMeal> meals;
  final Map<String, int> actualMinutes;
  final TiffinStatusCallback onStatus;
  final TiffinTimeCallback onActualTime;

  @override
  State<DayDetailContent> createState() => _DayDetailContentState();
}

class _DayDetailContentState extends State<DayDetailContent> {
  late final Map<String, MealStatus> _status = {
    for (final m in widget.meals) m.slotKey: m.status,
  };
  late final Map<String, int> _actual = Map.of(widget.actualMinutes);
  bool _busy = false;

  bool get _future => widget.date.compareTo(widget.today) > 0;
  bool get _past => widget.date.compareTo(widget.today) < 0;

  void _toast(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _guard(Future<void> Function() body) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await body();
    } catch (e) {
      if (mounted) _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<int?> _pickTime(int initial) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: initial ~/ 60, minute: initial % 60),
    );
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<void> _setStatus(DayMeal meal, MealStatus target) {
    final current = _status[meal.slotKey]!;
    if (target == current) return Future.value();
    return _guard(() async {
      int? minutes;
      var clear = false;
      if (target == MealStatus.taken) {
        if (_future) return _toast(_futureTakenMessage);
        if (_past) {
          minutes = await _pickTime(meal.scheduledMinutes);
          if (minutes == null) return;
        }
      } else if (current == MealStatus.taken) {
        final choice = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Clear the recorded time?'),
            actions: [
              TextButton(
                key: const ValueKey('tiffin-clear-time-cancel'),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              TextButton(
                key: const ValueKey('tiffin-clear-time-keep'),
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Keep time'),
              ),
              TextButton(
                key: const ValueKey('tiffin-clear-time-clear'),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Clear time'),
              ),
            ],
          ),
        );
        if (choice == null) return;
        clear = choice;
      }
      await widget.onStatus(
        meal,
        target,
        actualMinutes: minutes,
        clearRememberedTime: clear,
      );
      if (!mounted) return;
      setState(() {
        _status[meal.slotKey] = target;
        if (target != MealStatus.taken) {
          _actual.remove(meal.slotKey);
        } else if (minutes != null) {
          _actual[meal.slotKey] = minutes;
        }
      });
    });
  }

  Future<void> _editTime(DayMeal meal) => _guard(() async {
    final m = await _pickTime(_actual[meal.slotKey] ?? meal.scheduledMinutes);
    if (m == null) return;
    await widget.onActualTime(meal, m);
    if (mounted) setState(() => _actual[meal.slotKey] = m);
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return SafeArea(
      top: false,
      bottom: true,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          0,
          0,
          0,
          math.max(bottomInset, 16.0) + AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.hasPeriod)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Text(
                  'No subscription covers this date.',
                  key: const ValueKey('tiffin-no-period'),
                  style: AppText.body(p.muted),
                ),
              ),
            if (widget.meals.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  'No meals scheduled.',
                  style: AppText.body(p.muted),
                ),
              ),
            for (final meal in widget.meals) _mealTile(meal, p),
          ],
        ),
      ),
    );
  }

  Widget _mealTile(DayMeal meal, AppPalette p) {
    final status = _status[meal.slotKey]!;
    final actual = _actual[meal.slotKey];
    final delta = status == MealStatus.taken && actual != null
        ? actual - meal.scheduledMinutes
        : null;
    final enabled = widget.hasPeriod && !_busy;

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: p.muted.withValues(alpha: 0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(meal.slotName, style: AppText.bodyStrong(p.ink)),
          const SizedBox(height: 4),
          Text(
            'Scheduled ${_fmt(meal.scheduledMinutes)} · ${_label(status)}',
            key: ValueKey('tiffin-status-${meal.slotKey}'),
            style: AppText.caption(p.muted),
          ),
          if (actual != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Actual ${_fmt(actual)}'
                    '${delta == null ? '' : ' · ${earlyLateLabel(delta)}'}',
                    key: ValueKey('tiffin-actual-${meal.slotKey}'),
                    style: AppText.caption(p.income),
                  ),
                ),
                IconButton(
                  key: ValueKey('tiffin-edit-time-${meal.slotKey}'),
                  tooltip: 'Edit time',
                  icon: const Icon(Icons.edit, size: 16),
                  onPressed: enabled ? () => _editTime(meal) : null,
                ),
              ],
            ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              for (final s in MealStatus.values)
                ChoiceChip(
                  key: ValueKey('tiffin-action-${meal.slotKey}-${s.name}'),
                  label: Text(
                    _label(s),
                    style: TextStyle(
                      color: status == s ? p.onPrimary : p.ink,
                      fontWeight: status == s
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                  selected: status == s,
                  selectedColor: p.primary,
                  backgroundColor: p.surface2,
                  checkmarkColor: p.onPrimary,
                  showCheckmark: false,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: enabled ? (_) => _setStatus(meal, s) : null,
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _label(MealStatus s) =>
      '${s.name[0].toUpperCase()}${s.name.substring(1)}';
}
