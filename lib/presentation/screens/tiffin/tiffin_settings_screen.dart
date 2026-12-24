import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/app_routes.dart';
import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../../domain/tiffin/validators.dart';
import '../../providers/tiffin_providers.dart';
import '../settings/recurring_payments_screen.dart';
import 'tiffin_design.dart';
import 'tiffin_settings_widgets.dart';

/// Tiffin settings, grouped by what they change: provider and credit rules,
/// subscription periods, weekly meals (with their labels) and the linked
/// recurring payment. Groups that need a provider stay hidden behind a hint
/// until one exists.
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
                style: TextStyle(color: p.muted, fontSize: 15),
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      body = SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: TiffinTokens.maxWidth),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(
                TiffinTokens.page,
                8,
                TiffinTokens.page,
                32,
              ),
              children: [
                const _GroupTitle(
                  'Provider and credits',
                  'Who delivers your meals and what happens to unused credits.',
                ),
                _Group(
                  child: TiffinProviderForm(
                    initialName: config?.provider.name ?? '',
                    initialPolicy:
                        config?.policy ??
                        const CreditPolicy(CreditPolicyType.carryAll),
                    onSave:
                        ({
                          required String name,
                          required CreditPolicy policy,
                        }) => check(
                          notifier.saveProvider(name: name, policy: policy),
                        ),
                  ),
                ),
                const SizedBox(height: TiffinTokens.section + 8),
                const _GroupTitle(
                  'Subscription periods',
                  'Dates and number of meals in each plan.',
                ),
                if (config == null)
                  const _Hint('Save a provider first to add periods.')
                else
                  _Group(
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
                const SizedBox(height: TiffinTokens.section + 8),
                const _GroupTitle(
                  'Weekly meals',
                  'Pick a day, then name each meal and set its time.',
                ),
                if (config == null)
                  const _Hint('Save a provider first to set a schedule.')
                else
                  TiffinScheduleEditor(
                    config: config,
                    onSave:
                        ({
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
                const SizedBox(height: TiffinTokens.section + 8),
                const _GroupTitle(
                  'Recurring payment',
                  'The monthly payment linked to this tiffin.',
                ),
                Container(
                  decoration: tiffinSurface(p),
                  child: InkWell(
                    key: const ValueKey('tiffin-settings-recurring'),
                    borderRadius: BorderRadius.circular(TiffinTokens.rSurface),
                    onTap: () => AppRoutes.push(
                      context,
                      const RecurringPaymentsScreen(),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 60),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: [
                            Icon(Icons.repeat_rounded, color: p.muted),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Text(
                                'Manage recurring payments',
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
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: const Text('Tiffin settings'),
        backgroundColor: p.background,
        scrolledUnderElevation: 0,
      ),
      body: body,
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title, this.subtitle);
  final String title, subtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: TextStyle(
                color: p.ink,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(subtitle, style: TextStyle(color: p.muted, fontSize: 14)),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: tiffinSurface(context.palette),
    child: child,
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      text,
      key: const ValueKey('tiffin-settings-hint'),
      style: TextStyle(color: context.palette.muted, fontSize: 14),
    ),
  );
}
