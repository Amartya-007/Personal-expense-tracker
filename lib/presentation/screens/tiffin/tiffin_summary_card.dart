import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/navigation/app_routes.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../data/models/recurring_payment_model.dart';
import '../../../domain/tiffin/ledger.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../providers/recurring_providers.dart';
import '../../screens/settings/recurring_payments_screen.dart';
import '../../widgets/animated_progress_bar.dart';
import '../../widgets/app_card.dart';

/// Period summary: provider, range, counts, balance, consumed progress,
/// and integrated recurring payment information.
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
  final String? periodStart; // 'YYYY-MM-DD'
  final String? periodEnd;

  static final _fmt = DateFormat('d MMM yyyy');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final s = summary;

    final recurringList = ref.watch(recurringListProvider).valueOrNull ?? [];
    RecurringPaymentModel? tiffinPayment;
    for (final r in recurringList) {
      if (r.name.toLowerCase().contains('tiffin')) {
        tiffinPayment = r;
        break;
      }
    }

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  providerName,
                  style: AppText.title(p.ink),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: p.primarySoft,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  'Active Plan',
                  style: AppText.caption(p.primary).copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          if (s == null || periodStart == null || periodEnd == null)
            Text(
              'No subscription covers this date',
              style: AppText.caption(p.muted),
            )
          else ...[
            Text(
              '${_fmt.format(parseIsoDate(periodStart!))} – '
              '${_fmt.format(parseIsoDate(periodEnd!))}',
              style: AppText.caption(p.muted),
            ),
            const SizedBox(height: AppSpacing.md),
            _balance(p, s),
            const SizedBox(height: AppSpacing.sm),
            _bar(p, s),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.lg,
              runSpacing: AppSpacing.sm,
              children: [
                _stat(p, 'Allocation', s.allocation),
                _stat(p, 'Carried forward', s.carriedIn),
                _stat(p, 'Consumed', s.consumed),
                _stat(p, 'Skipped', s.skipped),
                _stat(p, 'Pending', s.pending),
              ],
            ),
          ],

          const SizedBox(height: AppSpacing.md),
          const Divider(height: 1),
          const SizedBox(height: AppSpacing.md),

          // Recurring Payment Integration Tile
          InkWell(
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: () {
              AppRoutes.push(context, const RecurringPaymentsScreen());
            },
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: p.muted.withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: p.primarySoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.repeat_rounded,
                      size: 20,
                      color: p.primary,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tiffinPayment != null
                              ? 'Monthly Payment: ₹${tiffinPayment.amount.toStringAsFixed(0)}'
                              : 'Tiffin Monthly Payment',
                          style: AppText.bodyStrong(p.ink),
                        ),
                        Text(
                          tiffinPayment != null
                              ? 'Next due: ${_fmt.format(tiffinPayment.nextDueDate)} (${tiffinPayment.frequency})'
                              : 'Link or manage recurring tiffin payment',
                          style: AppText.caption(p.muted),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: p.muted,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _balance(AppPalette p, PeriodSummary s) {
    final over = s.available < 0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          over ? 'over by ${-s.available}' : '${s.available}',
          style: AppText.display(over ? p.expense : p.ink),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(over ? 'meals' : 'available credits', style: AppText.caption(p.muted)),
      ],
    );
  }

  Widget _bar(AppPalette p, PeriodSummary s) {
    final total = s.consumed + (s.available < 0 ? 0 : s.available);
    final value = total <= 0 ? (s.consumed > 0 ? 1.0 : 0.0) : s.consumed / total;
    return Semantics(
      label: 'Consumed ${s.consumed}, remaining ${s.available < 0 ? 0 : s.available}',
      child: AnimatedProgressBar(
        value: value,
        color: s.available < 0 ? p.expense : p.primary,
      ),
    );
  }

  Widget _stat(AppPalette p, String label, int value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$value', style: AppText.bodyStrong(p.ink)),
          Text(label, style: AppText.caption(p.muted)),
        ],
      );
}
