import 'package:flutter/material.dart';

import '../../../core/theme/app_haptics.dart';
import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import 'tiffin_design.dart';

/// One scheduled meal with inline status control.
///
/// A three-way segmented control (Taken, Skipped, Pending) handles the routine
/// changes in one tap. "Cancelled" is rare, so it lives in the overflow menu.
/// Every control has a visible label and a 48dp tap target.
class TiffinMealCard extends StatefulWidget {
  const TiffinMealCard({
    super.key,
    required this.meal,
    required this.enabled,
    required this.onStatusChanged,
  });
  final DayMeal meal;
  final bool enabled;
  final Future<void> Function(MealStatus) onStatusChanged;

  @override
  State<TiffinMealCard> createState() => _TiffinMealCardState();
}

class _TiffinMealCardState extends State<TiffinMealCard> {
  static const _segments = [
    MealStatus.taken,
    MealStatus.skipped,
    MealStatus.pending,
  ];

  bool _busy = false;

  Future<void> _change(MealStatus status) async {
    if (_busy || status == widget.meal.status) return;
    AppHaptics.select();
    setState(() => _busy = true);
    try {
      await widget.onStatusChanged(status);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _impact(MealStatus s) => switch (s) {
    MealStatus.taken => 'Uses 1 meal credit',
    MealStatus.pending => 'Marking taken uses 1 meal credit',
    MealStatus.skipped => 'Skipped. No credit used',
    MealStatus.cancelled => 'Cancelled. No credit used',
  };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final meal = widget.meal;
    final status = meal.status;
    final time = TimeOfDay(
      hour: meal.scheduledMinutes ~/ 60,
      minute: meal.scheduledMinutes % 60,
    ).format(context);
    final canAct = widget.enabled && !_busy;
    final motion = tiffinMotion(context);

    return Semantics(
      container: true,
      label: '${meal.slotName}, $time, ${status.label}',
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        decoration: tiffinSurface(p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: motion,
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: status.tint(p),
                    borderRadius: BorderRadius.circular(TiffinTokens.rControl),
                  ),
                  child: AnimatedSwitcher(
                    duration: motion,
                    child: _busy
                        ? Center(
                            key: const ValueKey('busy'),
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: status.color(p),
                              ),
                            ),
                          )
                        : Icon(
                            status.icon,
                            key: ValueKey(status),
                            color: status.color(p),
                            size: 22,
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        meal.slotName,
                        softWrap: true,
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$time  ·  ${status.label}',
                        softWrap: true,
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<MealStatus>(
                  tooltip: 'More options for ${meal.slotName}',
                  enabled: canAct,
                  icon: Icon(Icons.more_horiz_rounded, color: p.muted),
                  onSelected: _change,
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      key: ValueKey('tiffin-meal-${meal.slotKey}-cancelled'),
                      value: MealStatus.cancelled,
                      enabled: status != MealStatus.cancelled,
                      child: const Text('Mark as cancelled'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(
                    TiffinTokens.rControl + 2,
                  ),
                ),
                child: Row(
                  children: [
                    for (final s in _segments)
                      Expanded(
                        child: _Segment(
                          key: ValueKey(
                            'tiffin-meal-${meal.slotKey}-${s.name}',
                          ),
                          status: s,
                          selected: status == s,
                          mealName: meal.slotName,
                          onTap: canAct ? () => _change(s) : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 12, 0),
              child: Text(
                widget.enabled
                    ? _impact(status)
                    : 'No subscription covers this day',
                style: TextStyle(color: p.muted, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.status,
    required this.selected,
    required this.mealName,
    required this.onTap,
  });

  final MealStatus status;
  final bool selected;
  final String mealName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onTap != null;
    // Selected text stays in the ink colour so it never inherits a low-contrast
    // status colour; the icon and tint carry the status.
    final fg = selected
        ? p.ink
        : (enabled ? p.muted : p.muted.withValues(alpha: 0.5));

    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: '${status.label} for $mealName',
      excludeSemantics: true,
      onTap: onTap,
      child: AnimatedContainer(
        duration: tiffinMotion(context),
        curve: Curves.easeOutCubic,
        constraints: const BoxConstraints(minHeight: 44),
        decoration: BoxDecoration(
          color: selected ? status.tint(p) : Colors.transparent,
          borderRadius: BorderRadius.circular(TiffinTokens.rControl),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(TiffinTokens.rControl),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      status.icon,
                      size: 16,
                      color: selected ? status.color(p) : fg,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      status.label,
                      style: TextStyle(
                        color: fg,
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
