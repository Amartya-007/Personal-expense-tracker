import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/app_routes.dart';
import '../../../core/permissions/permission_service.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_text.dart';
import '../../../services/backup/data_reset_service.dart';
import '../../providers/account_providers.dart';
import '../../providers/auth_provider.dart';
import '../../providers/data_refresh.dart';
import '../../providers/recurring_providers.dart';
import '../../providers/settings_providers.dart';
import '../../providers/sms_review_providers.dart';
import '../../providers/transaction_providers.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/fade_slide_in.dart';
import '../../widgets/list_widgets.dart';
import '../../widgets/pressable.dart';
import '../../widgets/section_header.dart';
import '../../widgets/segmented_tabs.dart';
import '../../widgets/sms_permission_help.dart';
import '../legal/about_screen.dart';
import '../onboarding/onboarding_screen.dart';
import '../sms_review/sms_review_screen.dart';
import 'accounts_management_screen.dart';
import 'backup_restore_screen.dart';
import 'categories_management_screen.dart';
import 'logs_screen.dart';
import 'receipt_gallery_screen.dart';
import 'recently_deleted_screen.dart';
import 'recurring_payments_screen.dart';
import 'tags_management_screen.dart';
import '../tiffin/tiffin_screen.dart';
import '../khata/khata_list_screen.dart';
import '../../providers/contact_providers.dart';
import '../../../services/contacts/contact_service.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      if (mounted) {
        ref.read(contactPermissionControllerProvider.notifier).refreshStatus();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      ref.read(contactPermissionControllerProvider.notifier).refreshStatus();
    }
  }

  Future<void> _editName(BuildContext context, String current) async {
    final values = await showFieldsSheet(
      context,
      title: 'Your name',
      submitLabel: 'Save',
      fields: [
        FieldSpec(
          label: 'Name',
          hint: 'What should we call you?',
          initial: current,
          required: true,
          maxLength: 40,
          showCounter: true,
        ),
      ],
    );
    if (values == null) return;
    await ref.read(userNameProvider.notifier).setUserName(values[0]);
  }

  /// Turning a feature on asks for the OS permission first; if it is refused
  /// the switch stays off and the user is told why.
  Future<void> _togglePermissionPref({
    required BuildContext context,
    required bool value,
    required BoolPrefNotifier notifier,
    required Future<bool> Function() requestPermission,
    required String deniedMessage,
    VoidCallback? onDenied,
    VoidCallback? onChanged,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    if (value) {
      final granted = await requestPermission();
      if (!granted) {
        await notifier.set(false);
        onChanged?.call();
        if (onDenied != null) {
          onDenied();
        } else {
          messenger.showSnackBar(SnackBar(content: Text(deniedMessage)));
        }
        return;
      }
    }
    await notifier.set(value);
    onChanged?.call();
  }

  /// Reloading the rules re-runs [ReminderScheduler.sync] with the saved prefs.
  void _resyncReminders() =>
      ref.read(recurringListProvider.notifier).loadRecurringPayments();

  Future<void> _toggleBiometrics(BuildContext context, bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    final success = await ref
        .read(authProvider.notifier)
        .toggleBiometrics(value);
    if (!success && value) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Unable to enable biometrics. Make sure a fingerprint, face or screen lock is set up in Android Settings.',
          ),
        ),
      );
    }
  }

  void _showAppearanceSheet(BuildContext context) {
    AppBottomSheet.show<void>(
      context,
      title: 'Appearance',
      builder: (_) => Consumer(
        builder: (context, ref, _) {
          // Watched inside the sheet so the selection updates live. (This used
          // to call ref.watch from a tap callback, which Riverpod rejects.)
          final mode = ref.watch(themeModeProvider);
          return SegmentedTabs(
            options: const ['Light', 'Dark'],
            selected: mode == ThemeMode.dark ? 'Dark' : 'Light',
            onSelected: (label) => ref
                .read(themeModeProvider.notifier)
                .setThemeMode(
                  label == 'Dark' ? ThemeMode.dark : ThemeMode.light,
                ),
          );
        },
      ),
    );
  }

  Future<bool> _requestNotificationPermission() async {
    final android = FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    // Null on platforms without a runtime notification permission.
    return await android?.requestNotificationsPermission() ?? true;
  }

  void _showLeadDaysSheet(BuildContext context) {
    AppBottomSheet.show<void>(
      context,
      title: 'Remind me',
      builder: (_) => Consumer(
        builder: (context, ref, _) {
          final days = ref.watch(reminderLeadDaysProvider);
          return SegmentedTabs(
            options: const ['1 day', '2 days', '3 days'],
            selected: days == 1 ? '1 day' : '$days days',
            onSelected: (label) async {
              await ref
                  .read(reminderLeadDaysProvider.notifier)
                  .set(int.parse(label.substring(0, 1)));
              _resyncReminders();
            },
          );
        },
      ),
    );
  }

  void _showAbout(BuildContext context) {
    AppRoutes.push(context, const AboutScreen());
  }

  /// Deletes all app data after confirmation. A safety backup is made first
  /// (silently); if it cannot be made, or the deletion fails, nothing changes.
  Future<void> _deleteAllData(BuildContext context) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    final confirmed = await confirmDestructive(
      context,
      title: 'Delete all data?',
      message: 'This permanently erases every transaction, account, budget, recurring payment, tiffin record, tag, receipt and log on this phone, and MyKhata starts fresh.\n\nA safety backup is created automatically first and kept in this app\'s private storage (the newest 3 are kept). If it cannot be created, nothing is deleted.',
      confirmLabel: 'Delete everything',
    );
    if (!confirmed || !context.mounted) return;

    // Block the screen while the backup and deletion run.
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              SizedBox(width: 20),
              Expanded(child: Text('Backing up, then deleting…')),
            ],
          ),
        ),
      ),
    );

    String? failure;
    try {
      await DataResetService().deleteAllData();
    } on DataResetException catch (e) {
      failure = e.message;
    } catch (_) {
      failure =
          'Something went wrong. Please check your data before trying again.';
    }

    navigator.pop(); // close the progress dialog
    if (failure != null) {
      messenger.showSnackBar(SnackBar(content: Text(failure)));
      return;
    }

    // Bring in-memory state in line with the now-empty database.
    ref.read(transactionListProvider.notifier).clearFilters();
    ref.invalidate(userNameProvider);
    ref.invalidate(defaultUpiAccountProvider);
    ref.read(mainTabProvider.notifier).state = 0;
    await refreshAllAppData(ref);

    // Back to the first-run flow (it creates the first account).
    AppRoutes.fadeResetTo(navigator, const OnboardingScreen());
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'All data deleted. A safety backup was kept in private app storage.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final auth = ref.watch(authProvider);
    final name = ref.watch(userNameProvider);
    final smsOn = ref.watch(autoSmsDetectionProvider);
    final locationOn = ref.watch(autoLocationCaptureProvider);
    final contactPerm = ref.watch(contactPermissionControllerProvider);
    final themeMode = ref.watch(themeModeProvider);
    final remindersOn = ref.watch(recurringRemindersProvider);
    final leadDays = ref.watch(reminderLeadDaysProvider);
    final waiting = ref.watch(smsQueueProvider('detected')).value?.length ?? 0;
    final primaryAccount = (ref.watch(accountListProvider).value ?? const [])
        .where((a) => a.isPrimary)
        .firstOrNull;

    Widget section(int index, String title, List<Widget> rows) => FadeSlideIn(
      index: index,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(title: title),
          SettingsGroup(children: rows),
        ],
      ),
    );

    Switch toggle(bool value, ValueChanged<bool> onChanged) =>
        Switch(value: value, activeThumbColor: p.primary, onChanged: onChanged);

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            18,
            16,
            18,
            MediaQuery.of(context).padding.bottom + 130,
          ),
          children: [
            FadeSlideIn(child: Text('Settings', style: AppText.display(p.ink))),
            const SizedBox(height: 16),

            // Profile: now shows (and edits) the real saved name instead of a
            // hardcoded one.
            FadeSlideIn(
              index: 1,
              child: Pressable(
                onTap: () => _editName(context, name),
                scale: 0.98,
                child: AppCard(
                  gradient: p.heroGradientSoft,
                  radius: AppRadius.profile,
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          name.isEmpty
                              ? '👤'
                              : String.fromCharCode(name.runes.first)
                                    .toUpperCase(),
                          style: AppText.title(Colors.white)
                              .copyWith(fontSize: 24),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name.isEmpty ? 'Add your name' : name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.title(Colors.white),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Local profile · INR · No account needed',
                              style: AppText.caption(
                                Colors.white.withValues(alpha: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.edit_rounded,
                        color: Colors.white70,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 22),

            section(2, 'Manage', [
              ListRowTile(
                emoji: '🏦',
                title: 'Accounts',
                subtitle: primaryAccount == null
                    ? null
                    : 'Primary: ${primaryAccount.name}',
                onTap: () =>
                    AppRoutes.push(context, const AccountsManagementScreen()),
              ),
              ListRowTile(
                emoji: '🏷',
                title: 'Categories',
                onTap: () =>
                    AppRoutes.push(context, const CategoriesManagementScreen()),
              ),
              ListRowTile(
                emoji: '#️⃣',
                title: 'Tags',
                onTap: () =>
                    AppRoutes.push(context, const TagsManagementScreen()),
              ),
              ListRowTile(
                emoji: '🔁',
                title: 'Recurring payments',
                onTap: () =>
                    AppRoutes.push(context, const RecurringPaymentsScreen()),
              ),
              ListRowTile(
                emoji: '🍱',
                title: 'Tiffin tracker',
                onTap: () => AppRoutes.push(context, const TiffinScreen()),
              ),
              ListRowTile(
                emoji: '🧾',
                title: 'Receipts',
                onTap: () =>
                    AppRoutes.push(context, const ReceiptGalleryScreen()),
              ),
              ListRowTile(
                emoji: '👥',
                title: 'Khata · People ledger',
                subtitle: 'Track money lent and borrowed with people',
                onTap: () => AppRoutes.push(context, const KhataListScreen()),
              ),
            ]),
            const SizedBox(height: 22),

            // These two used to be a "SMS Detection" link and a "Location" row
            // that only showed a snack bar; the onboarding choices behind them
            section(3, 'Automation & Permissions', [
              ListRowTile(
                emoji: '💬',
                title: 'Detect bank SMS',
                subtitle: 'Queue transaction messages for your review',
                trailing: toggle(
                  smsOn,
                  (v) => _togglePermissionPref(
                    context: context,
                    value: v,
                    notifier: ref.read(autoSmsDetectionProvider.notifier),
                    requestPermission: PermissionService.requestSmsPermission,
                    deniedMessage: 'SMS permission is needed to detect bank messages. You can allow it in Android Settings.',
                    // Android often blocks this for sideloaded apps; show how
                    // to unblock it (or paste messages instead).
                    onDenied: () => showSmsPermissionHelp(
                      context,
                      onPaste: () =>
                          AppRoutes.push(context, const SmsReviewScreen()),
                    ),
                  ),
                ),
              ),
              ListRowTile(
                emoji: '📨',
                title: 'Review detected messages',
                subtitle: waiting > 0
                    ? '$waiting waiting for review'
                    : 'Nothing waiting',
                onTap: () => AppRoutes.push(context, const SmsReviewScreen()),
              ),
              ListRowTile(
                emoji: '📍',
                title: 'Save location with expenses',
                subtitle: 'Captured only at the moment you save',
                trailing: toggle(
                  locationOn,
                  (v) => _togglePermissionPref(
                    context: context,
                    value: v,
                    notifier: ref.read(autoLocationCaptureProvider.notifier),
                    requestPermission:
                        PermissionService.requestLocationPermission,
                    deniedMessage: 'Location permission is needed. You can allow it in Android Settings.',
                  ),
                ),
              ),
              ListRowTile(
                emoji: '⏰',
                title: 'Recurring payment reminders',
                subtitle: 'A notification before a payment is due',
                trailing: toggle(
                  remindersOn,
                  (v) => _togglePermissionPref(
                    context: context,
                    value: v,
                    notifier: ref.read(recurringRemindersProvider.notifier),
                    requestPermission: _requestNotificationPermission,
                    onChanged: _resyncReminders,
                    deniedMessage: 'Notification permission is needed for reminders. You can allow it in Android Settings.',
                  ),
                ),
              ),
              if (remindersOn)
                ListRowTile(
                  emoji: '📅',
                  title: 'Remind me',
                  subtitle:
                      '$leadDays ${leadDays == 1 ? 'day' : 'days'} before the due date',
                  onTap: () => _showLeadDaysSheet(context),
                ),
              ListRowTile(
                emoji: '👥',
                title: 'Contacts for expense splitting',
                subtitle: switch (contactPerm) {
                  ContactPermissionState.granted =>
                    'Granted · Read contacts enabled',
                  ContactPermissionState.denied =>
                    'Denied · Tap to request or view details',
                  ContactPermissionState.permanentlyDenied =>
                    'Blocked in Settings · Tap to open App Settings',
                  ContactPermissionState.restricted =>
                    'Restricted or unavailable on device',
                  ContactPermissionState.notRequested =>
                    'Not requested · Tap to allow access',
                },
                trailing: contactPerm.isGranted
                    ? Icon(
                        Icons.check_circle_rounded,
                        color: p.primary,
                        size: 20,
                      )
                    : Icon(
                        Icons.chevron_right_rounded,
                        color: p.muted,
                        size: 20,
                      ),
                onTap: () async {
                  if (contactPerm.isGranted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Contact permission is granted. You can revoke it anytime in Android App Settings. Manual entry is always available.',
                        ),
                      ),
                    );
                  } else if (contactPerm.isPermanentlyDenied) {
                    final shouldOpen = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Contact Permission Blocked'),
                        content: const Text(
                          'Contact access is disabled in Android Settings. To enable it, open App Settings and grant Contacts permission.\n\n'
                          'Note: You can still add people manually without granting contact access.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Open Settings'),
                          ),
                        ],
                      ),
                    );
                    if (shouldOpen == true) {
                      await ref
                          .read(contactPermissionControllerProvider.notifier)
                          .openSettings();
                    }
                  } else if (contactPerm == ContactPermissionState.restricted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Contact reading is restricted or unavailable on this device. You can still add people manually.',
                        ),
                      ),
                    );
                  } else {
                    final shouldRequest = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Allow Contact Access?'),
                        content: const Text(
                          'MyKhata uses contact access only to make it easy to select friends and phone numbers when splitting expenses or creating groups.\n\n'
                          '• Contacts are never synced or uploaded to any server.\n'
                          '• Only people you explicitly select are saved locally.\n'
                          '• This permission is optional. Manual entry is always supported.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Allow Access'),
                          ),
                        ],
                      ),
                    );
                    if (shouldRequest == true) {
                      final granted = await ref
                          .read(contactPermissionControllerProvider.notifier)
                          .requestPermission();
                      if (!context.mounted) return;
                      if (!granted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Contact permission was not granted. Manual entry is still available.',
                            ),
                          ),
                        );
                      }
                    }
                  }
                },
              ),
            ]),
            const SizedBox(height: 22),

            section(4, 'Data', [
              ListRowTile(
                emoji: '💾',
                title: 'Backup & data',
                subtitle: 'Backup, restore, export and import',
                onTap: () =>
                    AppRoutes.push(context, const BackupRestoreScreen()),
              ),
              ListRowTile(
                emoji: '🗑',
                title: 'Recently deleted',
                onTap: () =>
                    AppRoutes.push(context, const RecentlyDeletedScreen()),
              ),
            ]),
            const SizedBox(height: 22),

            section(5, 'App', [
              ListRowTile(
                emoji: '🔒',
                title: 'Biometric lock',
                subtitle: 'Ask for fingerprint, face or PIN on open',
                trailing: toggle(
                  auth.isBiometricsEnabled,
                  (v) => _toggleBiometrics(context, v),
                ),
              ),
              ListRowTile(
                emoji: '👁️',
                title: 'Hide balances & amounts',
                subtitle: 'Mask sensitive figures across screens',
                trailing: toggle(
                  ref.watch(privacyModeProvider),
                  (v) => ref.read(privacyModeProvider.notifier).set(v),
                ),
              ),
              ListRowTile(
                emoji: '📳',
                title: 'Haptic feedback',
                subtitle: 'Gentle vibration on taps and selections',
                trailing: toggle(
                  ref.watch(hapticsEnabledProvider),
                  (v) =>
                      ref.read(hapticsEnabledProvider.notifier).setEnabled(v),
                ),
              ),
              ListRowTile(
                emoji: '🎨',
                title: 'Appearance',
                subtitle: themeMode == ThemeMode.dark ? 'Dark' : 'Light',
                onTap: () => _showAppearanceSheet(context),
              ),

              ListRowTile(
                emoji: '📋',
                title: 'Logs',
                subtitle: 'View app activity and errors',
                onTap: () => AppRoutes.push(context, const LogsScreen()),
              ),
              ListRowTile(
                emoji: 'ℹ️',
                title: 'About MyKhata',
                subtitle: 'Version and details',
                onTap: () => _showAbout(context),
              ),
            ]),
            const SizedBox(height: 22),

            FadeSlideIn(
              index: 6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(title: 'Danger zone'),
                  AppCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Erases everything on this phone and starts MyKhata fresh. A safety backup is made automatically first; if that fails, nothing is deleted.',
                          style: AppText.caption(p.muted),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: () => _deleteAllData(context),
                          icon: const Icon(Icons.delete_forever_rounded),
                          label: const Text('Delete All Data'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: p.expense,
                            side: BorderSide(
                              color: p.expense.withValues(alpha: 0.5),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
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
      ),
    );
  }
}
