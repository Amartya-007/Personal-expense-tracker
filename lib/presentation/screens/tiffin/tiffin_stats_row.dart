import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/month_view.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import 'tiffin_design.dart';

/// Month overview: one headline figure, one proportion bar and a legend.
/// Replaces the former grid of six equal metric cards.
class TiffinStatsRow extends StatelessWidget {
  const TiffinStatsRow({
    super.key,
    required this.stats,
    required this.remaining,
  });

  final MonthStats stats;
  final int remaining;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final st = stats;

    return Semantics(
      container: true,
      label:
          '${st.percent} percent of ${st.scheduled} scheduled meals taken. '
          '${st.taken} taken, ${st.skipped} skipped, ${st.pending} pending. '
          '${remaining < 0 ? 'Over limit by ${-remaining}' : '$remaining credits remaining'}.',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: tiffinSurface(p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '${st.percent}%',
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'taken · ${st.taken} of ${st.scheduled} meals',
                    style: TextStyle(color: p.muted, fontSize: 14),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _Proportion(stats: st),
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Legend(status: MealStatus.taken, value: st.taken),
                _Legend(status: MealStatus.skipped, value: st.skipped),
                _Legend(status: MealStatus.pending, value: st.pending),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        remaining < 0 ? 'over ${-remaining}' : '$remaining',
                        maxLines: 1,
                        style: TextStyle(
                          color: remaining < 0 ? p.expense : p.ink,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 14,
                              color: p.muted,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                'Credits',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.muted, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Proportion extends StatelessWidget {
  const _Proportion({required this.stats});
  final MonthStats stats;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final parts = <(MealStatus, int)>[
      (MealStatus.taken, stats.taken),
      (MealStatus.skipped, stats.skipped),
      (MealStatus.pending, stats.pending < 0 ? 0 : stats.pending),
    ].where((e) => e.$2 > 0).toList();

    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Container(
        height: 8,
        color: p.surface2,
        child: Row(
          children: [
            for (var i = 0; i < parts.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              Expanded(
                flex: parts[i].$2,
                child: ColoredBox(
                  color: parts[i].$1 == MealStatus.pending
                      ? p.muted.withValues(alpha: 0.35)
                      : parts[i].$1.color(p),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.status, required this.value});
  final MealStatus status;
  final int value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: TextStyle(
              color: p.ink,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(status.icon, size: 14, color: status.color(p)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    status.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.muted, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
