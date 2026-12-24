import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/navigation/app_routes.dart';
import '../../../core/theme/app_palette.dart';
import '../../../data/models/recurring_payment_model.dart';
import '../../../domain/tiffin/ledger.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../providers/recurring_providers.dart';
import '../../screens/settings/recurring_payments_screen.dart';
import 'tiffin_design.dart';

/// Account-style overview: the credit balance is the one large number,
/// everything else is quiet supporting detail on a single flat surface.
class TiffinSummaryCard extends ConsumerWidget {
  const TiffinSummaryCard({
    super.key,
    required this.providerName,
    required this.summary,
    this.periodStart,
    this.periodEnd,
  });

  final String providerName;
  final PeriodSummary? summary;
  final String? periodStart;
  final String? periodEnd;

  static final _fmt = DateFormat('d MMM');
  static final _fmtYear = DateFormat('d MMM yyyy');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final s = summary;
    final hasPeriod = s != null && periodStart != null && periodEnd != null;

    RecurringPaymentModel? payment;
    for (final r in ref.watch(recurringListProvider).valueOrNull ?? const []) {
      if (r.name.toLowerCase().contains('tiffin')) {
        payment = r;
        break;
      }
    }

    return Container(
      decoration: tiffinSurface(p),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      providerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (hasPeriod)
                      Text(
                        '${_fmt.format(parseIsoDate(periodStart!))} to '
                        '${_fmtYear.format(parseIsoDate(periodEnd!))}',
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _PlanState(active: hasPeriod),
            ],
          ),
          const SizedBox(height: 20),
          if (!hasPeriod)
            Text(
              'No subscription covers this date',
              style: TextStyle(color: p.muted, fontSize: 15),
            )
          else ...[
            _Balance(available: s.available),
            const SizedBox(height: 16),
            _Bar(summary: s),
            const SizedBox(height: 20),
            Row(
              children: [
                _Metric(label: 'Taken', value: s.consumed),
                _Metric(label: 'Skipped', value: s.skipped),
                _Metric(label: 'Pending', value: s.pending),
                _Metric(label: 'Carried', value: s.carriedIn),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Divider(height: 1, color: tiffinHairline(p)),
          InkWell(
            key: const ValueKey('tiffin-open-recurring'),
            borderRadius: BorderRadius.circular(TiffinTokens.rControl),
            onTap: () =>
                AppRoutes.push(context, const RecurringPaymentsScreen()),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                children: [
                  Icon(Icons.repeat_rounded, size: 20, color: p.muted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          payment != null
                              ? 'Monthly payment ₹${payment.amount.toStringAsFixed(0)}'
                              : 'Monthly payment',
                          style: TextStyle(
                            color: p.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          payment != null
                              ? 'Due ${_fmtYear.format(payment.nextDueDate)} · ${payment.frequency}'
                              : 'Link or manage a recurring payment',
                          style: TextStyle(color: p.muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: p.muted),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanState extends StatelessWidget {
  const _PlanState({required this.active});
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = active ? p.primary : p.muted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          active ? Icons.circle : Icons.circle_outlined,
          size: 8,
          color: color,
        ),
        const SizedBox(width: 6),
        Text(
          active ? 'Active' : 'No plan',
          style: TextStyle(
            color: color,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _Balance extends StatelessWidget {
  const _Balance({required this.available});
  final int available;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final over = available < 0;
    final color = over ? p.expense : p.ink;
    return Semantics(
      label: over
          ? 'Over the limit by ${-available} meals'
          : '$available meal credits left',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: available.abs().toDouble()),
            duration: tiffinMotion(context, const Duration(milliseconds: 420)),
            curve: Curves.easeOutCubic,
            builder: (context, v, child) => Text(
              '${over ? '-' : ''}${v.round()}',
              style: TextStyle(
                color: color,
                fontSize: 56,
                height: 1.0,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              over ? 'meals over limit' : 'meal credits left',
              style: TextStyle(color: p.muted, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.summary});
  final PeriodSummary summary;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = summary;
    final left = s.available < 0 ? 0 : s.available;
    final total = s.consumed + left;
    final value = total <= 0
        ? (s.consumed > 0 ? 1.0 : 0.0)
        : s.consumed / total;
    return Semantics(
      label: 'Taken ${s.consumed}, remaining $left',
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: value.clamp(0.0, 1.0)),
          duration: tiffinMotion(context, const Duration(milliseconds: 420)),
          curve: Curves.easeOutCubic,
          builder: (context, v, child) => LinearProgressIndicator(
            value: v,
            minHeight: 6,
            backgroundColor: p.surface2,
            valueColor: AlwaysStoppedAnimation(
              s.available < 0 ? p.expense : p.primary,
            ),
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: Semantics(
        label: '$label $value',
        excludeSemantics: true,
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
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                style: TextStyle(color: p.muted, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
