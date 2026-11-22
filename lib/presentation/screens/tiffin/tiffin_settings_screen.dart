import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../../domain/tiffin/validators.dart';
import '../../providers/tiffin_providers.dart';
import '../../widgets/app_card.dart';
import '../../widgets/section_header.dart';
import 'tiffin_settings_widgets.dart';

/// Tiffin provider, subscription periods and weekly schedule. Periods and
/// schedule stay hidden behind a hint until a provider exists.
class TiffinSettingsScreen extends ConsumerWidget {
  const TiffinSettingsScreen({super.key});

  /// Shows the notifier's repository message after a failed save.
  void _reportFailure(BuildContext context, WidgetRef ref) {
    if (!context.mounted) return;
    final msg =
        ref.read(tiffinProvider).valueOrNull?.errorMessage ??
        'Could not save. Please try again.';
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final notifier = ref.read(tiffinProvider.notifier);
    final async = ref.watch(tiffinProvider);
    final config = async.valueOrNull?.config;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    Future<bool> check(Future<bool> f) async {
      final ok = await f;
      if (!ok && context.mounted) _reportFailure(context, ref);
      return ok;
    }

    Widget body;
    if (async.valueOrNull == null) {
      body = async.hasError
          ? Center(
              child: Text(
                'Could not load Tiffin settings.',
                style: AppText.caption(p.muted),
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      body = SafeArea(
        top: false,
        bottom: true,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            math.max(bottomInset, 16.0) + AppSpacing.xl,
          ),
          children: [
            const SectionHeader(title: 'Provider'),
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: TiffinProviderForm(
                initialName: config?.provider.name ?? '',
                initialPolicy:
                    config?.policy ??
                    const CreditPolicy(CreditPolicyType.carryAll),
                onSave: ({required String name, required CreditPolicy policy}) =>
                    check(notifier.saveProvider(name: name, policy: policy)),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const SectionHeader(title: 'Subscription periods'),
            if (config == null)
              const _Hint('Save a provider first to add periods.')
            else
              AppCard(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: TiffinPeriodsEditor(
                  periods: config.periods,
                  onCreate:
                      ({
                        required String start,
                        required String end,
                        required int allocation,
                      }) async {
                        final id = await notifier.createPeriod(
                          start: start,
                          end: end,
                          allocation: allocation,
                        );
                        if (id == null && context.mounted) {
                          _reportFailure(context, ref);
                        }
                        return id;
                      },
                  onUpdate: (id, {start, end, allocation}) => check(
                    notifier.updatePeriod(
                      id,
                      start: start,
                      end: end,
                      allocation: allocation,
                    ),
                  ),
                  onDelete: (id) => check(notifier.deletePeriod(id)),
                  onCountEntries: notifier.countEntriesInPeriod,
                ),
              ),
            const SizedBox(height: AppSpacing.lg),
            const SectionHeader(title: 'Weekly schedule'),
            if (config == null)
              const _Hint('Save a provider first to set a schedule.')
            else
              AppCard(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: TiffinScheduleEditor(
                  config: config,
                  onSave: ({
                    required String effectiveFrom,
                    required Map<int, List<SlotInput>> byWeekday,
                  }) async {
                    final ok = await check(
                      notifier.saveSchedule(
                        effectiveFrom: effectiveFrom,
                        byWeekday: byWeekday,
                      ),
                    );
                    if (ok && context.mounted) {
                      ScaffoldMessenger.of(context)
                        ..clearSnackBars()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('Schedule saved successfully'),
                          ),
                        );
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      }
                    }
                    return ok;
                  },
                ),
              ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: const Text('Tiffin settings'),
        backgroundColor: p.background,
      ),
      body: body,
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Text(
      text,
      key: const ValueKey('tiffin-settings-hint'),
      style: AppText.caption(context.palette.muted),
    ),
  );
}
