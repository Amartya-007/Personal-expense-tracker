import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../widgets/app_card.dart';

/// Clean statistics cards for the displayed month: scheduled, taken, skipped,
/// pending, consumption percent and remaining balance.
class TiffinStatsRow extends StatelessWidget {
  const TiffinStatsRow({
    super.key,
    required this.stats,
    required this.remaining,
  });

  final MonthStats stats;

  /// Remaining balance of the period; negative shows as "over by N".
  final int remaining;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final cards = <(String, String, Color, IconData)>[
      ('Scheduled', '${stats.scheduled}', p.ink, Icons.calendar_today_rounded),
      ('Taken', '${stats.taken}', p.income, Icons.check_circle_rounded),
      ('Skipped', '${stats.skipped}', p.secondary, Icons.skip_next_rounded),
      ('Pending', '${stats.pending}', p.muted, Icons.schedule_rounded),
      ('Consumed', '${stats.percent}%', p.primary, Icons.pie_chart_rounded),
      (
        'Remaining',
        remaining < 0 ? 'over by ${-remaining}' : '$remaining',
        remaining < 0 ? p.expense : p.ink,
        Icons.account_balance_wallet_rounded,
      ),
    ];

    return LayoutBuilder(
      builder: (context, c) {
        const gap = AppSpacing.sm;
        final cols = c.maxWidth >= 500 ? 6 : 3;
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value, color, icon) in cards)
              SizedBox(
                width: w,
                child: AppCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.md,
                  ),
                  child: Semantics(
                    label: '$label $value',
                    excludeSemantics: true,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, size: 16, color: color.withValues(alpha: 0.8)),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            value,
                            style: AppText.bodyStrong(color).copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption(p.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
