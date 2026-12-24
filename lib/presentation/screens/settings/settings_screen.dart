import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path_pkg;
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/permissions/permission_service.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/receipt_paths.dart';
import '../../../services/backup/data_reset_service.dart';
import '../../../services/contacts/contact_service.dart';
import '../../providers/account_providers.dart';
import '../../providers/auth_provider.dart';
import '../../providers/contact_providers.dart';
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
import '../khata/khata_list_screen.dart';
import '../legal/about_screen.dart';
import '../onboarding/onboarding_screen.dart';
import '../sms_review/sms_review_screen.dart';
import '../tiffin/tiffin_screen.dart';
import 'accounts_management_screen.dart';
import 'backup_restore_screen.dart';
import 'categories_management_screen.dart';
import 'logs_screen.dart';
import 'receipt_gallery_screen.dart';
import 'recently_deleted_screen.dart';
import 'recurring_payments_screen.dart';
import 'tags_management_screen.dart';

/// Lazily computes local SQLite database and receipts storage footprint when
/// the Settings screen is opened (never runs during startup).
final _localStorageSizeProvider = FutureProvider.autoDispose<String>((
  ref,
) async {
  var totalBytes = 0;

  try {
    final dbPath = await DatabaseHelper.instance.getDatabasePath();
    for (final candidate in [dbPath, '$dbPath-wal', '$dbPath-shm']) {
      final f = File(candidate);
      if (await f.exists()) {
        totalBytes += await f.length();
      }
    }
  } catch (_) {}

  try {
    final docsPath =
        ReceiptPaths.debugDocumentsDir ??
        (await getApplicationDocumentsDirectory()).path;
    final receiptsDir = Directory(path_pkg.join(docsPath, ReceiptPaths.folder));
    if (await receiptsDir.exists()) {
      await for (final entity in receiptsDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          totalBytes += await entity.length();
        }
      }
    }
  } catch (_) {}

  return _formatBytes(totalBytes);
});

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B on device';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB on device';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB on device';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB on device';
}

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

  Future<void> _handleContactPermissionTap(
    BuildContext context,
    ContactPermissionState contactPerm,
  ) async {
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
                'Contact access was not granted. You can still add people manually.',
              ),
            ),
          );
        }
      }
    }
  }

  /// Deletes all app data after confirmation. A safety backup is made first
  /// (silently); if it cannot be made, or the deletion fails, nothing changes.
  Future<void> _deleteAllData(BuildContext context) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    final confirmed = await confirmDestructive(
      context,
      title: 'Delete all data?',
      message:
          'This permanently erases every transaction, account, budget, recurring payment, tiffin record, tag, receipt and log on this phone, and MyKhata starts fresh.\n\nA safety backup is created automatically first and kept in this app\'s private storage (the newest 3 are kept). If it cannot be created, nothing is deleted.',
      confirmLabel: 'Delete everything',
    );
    if (!confirmed || !context.mounted) return;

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

    navigator.pop();
    if (failure != null) {
      messenger.showSnackBar(SnackBar(content: Text(failure)));
      return;
    }

    ref.read(transactionListProvider.notifier).clearFilters();
    ref.invalidate(userNameProvider);
    ref.invalidate(defaultUpiAccountProvider);
    ref.read(mainTabProvider.notifier).state = 0;
    await refreshAllAppData(ref);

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
    final privacyOn = ref.watch(privacyModeProvider);
    final hapticsOn = ref.watch(hapticsEnabledProvider);
    final waiting = ref.watch(smsQueueProvider('detected')).value?.length ?? 0;
    final storageSizeAsync = ref.watch(_localStorageSizeProvider);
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

    Widget iconBadge(IconData icon, Color tint) => Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: p.isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 20, color: tint),
    );

    Widget valuePill(String label, {Color? color}) {
      final fg = color ?? p.muted;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: fg.withValues(alpha: p.isDark ? 0.18 : 0.1),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.caption(fg).copyWith(fontWeight: FontWeight.w700),
        ),
      );
    }

    Switch toggle(bool value, ValueChanged<bool> onChanged) =>
        Switch(value: value, activeThumbColor: p.primary, onChanged: onChanged);

    final contactSubtitle = switch (contactPerm) {
      ContactPermissionState.granted => 'Access granted · Tap for details',
      ContactPermissionState.permanentlyDenied =>
        'Blocked in Android Settings · Tap to open',
      ContactPermissionState.denied =>
        'Permission denied · Manual entry available',
      ContactPermissionState.restricted =>
        'Restricted or unavailable on device',
      ContactPermissionState.notRequested =>
        'Optional · Tap to allow access',
    };

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18,
                MediaQuery.of(context).padding.bottom + 130,
              ),
              children: [
                FadeSlideIn(
                  child: Text('Settings', style: AppText.display(p.ink)),
                ),
                const SizedBox(height: 16),

                // ── Account & profile ──────────────────────────────────────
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
                            child: name.isEmpty
                                ? const Icon(
                                    Icons.person_rounded,
                                    color: Colors.white,
                                    size: 28,
                                  )
                                : Text(
                                    String.fromCharCode(
                                      name.runes.first,
                                    ).toUpperCase(),
                                    style: AppText.title(
                                      Colors.white,
                                    ).copyWith(fontSize: 24),
                                  ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name.isEmpty ? 'Add your name' : name,
                                  softWrap: true,
                                  style: AppText.title(Colors.white),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Local profile · Offline · INR (₹)',
                                  softWrap: true,
                                  style: AppText.caption(
                                    Colors.white.withValues(alpha: 0.85),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.edit_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                // ── Organize & manage ──────────────────────────────────────
                section(2, 'Manage', [
                  ListRowTile(
                    leading: iconBadge(
                      Icons.account_balance_rounded,
                      const Color(0xFF0F766E),
                    ),
                    title: 'Accounts',
                    subtitle: primaryAccount == null
                        ? 'Bank accounts & wallets'
                        : 'Primary: ${primaryAccount.name}',
                    onTap: () => AppRoutes.push(
                      context,
                      const AccountsManagementScreen(),
                    ),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.category_rounded,
                      const Color(0xFFF59E0B),
                    ),
                    title: 'Categories',
                    subtitle: 'Edit icons, colors, and custom groups',
                    onTap: () => AppRoutes.push(
                      context,
                      const CategoriesManagementScreen(),
                    ),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.label_rounded,
                      const Color(0xFF6366F1),
                    ),
                    title: 'Tags',
                    subtitle: 'Rename or remove transaction tags',
                    onTap: () => AppRoutes.push(
                      context,
                      const TagsManagementScreen(),
                    ),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.repeat_rounded,
                      const Color(0xFF3B82F6),
                    ),
                    title: 'Recurring payments',
                    subtitle: 'Bills, subscriptions, and EMIs',
                    onTap: () => AppRoutes.push(
                      context,
                      const RecurringPaymentsScreen(),
                    ),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.lunch_dining_rounded,
                      const Color(0xFFF97316),
                    ),
                    title: 'Tiffin tracker',
                    subtitle: 'Daily meal schedule and credits',
                    onTap: () =>
                        AppRoutes.push(context, const TiffinScreen()),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.receipt_long_rounded,
                      const Color(0xFF10B981),
                    ),
                    title: 'Receipts',
                    subtitle: 'View and zoom attached bill photos',
                    onTap: () =>
                        AppRoutes.push(context, const ReceiptGalleryScreen()),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.groups_rounded,
                      const Color(0xFF8B5CF6),
                    ),
                    title: 'Khata · People ledger',
                    subtitle: 'Shared expenses, groups, lent & borrowed',
                    onTap: () =>
                        AppRoutes.push(context, const KhataListScreen()),
                  ),
                ]),
                const SizedBox(height: 24),

                // ── Appearance ─────────────────────────────────────────────
                section(3, 'Appearance', [
                  ListRowTile(
                    leading: iconBadge(
                      themeMode == ThemeMode.dark
                          ? Icons.dark_mode_rounded
                          : Icons.light_mode_rounded,
                      const Color(0xFF8B5CF6),
                    ),
                    title: 'Theme',
                    subtitle: 'Switch between light and dark mode',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        valuePill(
                          themeMode == ThemeMode.dark ? 'Dark' : 'Light',
                          color: p.primary,
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: p.muted,
                        ),
                      ],
                    ),
                    onTap: () => _showAppearanceSheet(context),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.vibration_rounded,
                      const Color(0xFF64748B),
                    ),
                    title: 'Haptic feedback',
                    subtitle: 'Gentle vibration on taps and selections',
                    trailing: toggle(
                      hapticsOn,
                      (v) => ref
                          .read(hapticsEnabledProvider.notifier)
                          .setEnabled(v),
                    ),
                  ),
                ]),
                const SizedBox(height: 24),

                // ── Financial preferences ──────────────────────────────────
                section(4, 'Financial preferences', [
                  ListRowTile(
                    leading: iconBadge(
                      Icons.currency_rupee_rounded,
                      const Color(0xFF0D9488),
                    ),
                    title: 'Currency',
                    subtitle: 'Indian Rupee (₹) · en_IN numbering',
                    trailing: valuePill('INR'),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      privacyOn
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      const Color(0xFF0284C7),
                    ),
                    title: 'Hide balances & amounts',
                    subtitle: 'Mask sensitive figures across screens',
                    trailing: toggle(
                      privacyOn,
                      (v) => ref.read(privacyModeProvider.notifier).set(v),
                    ),
                  ),
                ]),
                const SizedBox(height: 24),

                // ── Notifications & automation ─────────────────────────────
                section(5, 'Notifications & automation', [
                  ListRowTile(
                    leading: iconBadge(
                      Icons.notifications_active_rounded,
                      const Color(0xFFF59E0B),
                    ),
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
                        deniedMessage:
                            'Notification permission is needed for reminders. You can allow it in Android Settings.',
                      ),
                    ),
                  ),
                  if (remindersOn)
                    ListRowTile(
                      leading: iconBadge(
                        Icons.event_rounded,
                        const Color(0xFFF59E0B),
                      ),
                      title: 'Remind me',
                      subtitle:
                          '$leadDays ${leadDays == 1 ? 'day' : 'days'} before the due date',
                      onTap: () => _showLeadDaysSheet(context),
                    ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.sms_rounded,
                      const Color(0xFF0F766E),
                    ),
                    title: 'Detect bank SMS',
                    subtitle: 'Queue transaction messages for your review',
                    trailing: toggle(
                      smsOn,
                      (v) => _togglePermissionPref(
                        context: context,
                        value: v,
                        notifier: ref.read(autoSmsDetectionProvider.notifier),
                        requestPermission:
                            PermissionService.requestSmsPermission,
                        deniedMessage:
                            'SMS permission is needed to detect bank messages. You can allow it in Android Settings.',
                        onDenied: () => showSmsPermissionHelp(
                          context,
                          onPaste: () => AppRoutes.push(
                            context,
                            const SmsReviewScreen(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.inbox_rounded,
                      const Color(0xFF3B82F6),
                    ),
                    title: 'Review detected messages',
                    subtitle: waiting > 0
                        ? '$waiting waiting for review'
                        : 'Nothing waiting',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (waiting > 0) ...[
                          valuePill('$waiting', color: p.primary),
                          const SizedBox(width: 4),
                        ],
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: p.muted,
                        ),
                      ],
                    ),
                    onTap: () =>
                        AppRoutes.push(context, const SmsReviewScreen()),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.location_on_rounded,
                      const Color(0xFFEC4899),
                    ),
                    title: 'Save location with expenses',
                    subtitle: 'Captured only at the moment you save',
                    trailing: toggle(
                      locationOn,
                      (v) => _togglePermissionPref(
                        context: context,
                        value: v,
                        notifier: ref.read(
                          autoLocationCaptureProvider.notifier,
                        ),
                        requestPermission:
                            PermissionService.requestLocationPermission,
                        deniedMessage:
                            'Location permission is needed. You can allow it in Android Settings.',
                      ),
                    ),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.contacts_rounded,
                      const Color(0xFF10B981),
                    ),
                    title: 'Contacts for expense splitting',
                    subtitle: contactSubtitle,
                    trailing: contactPerm.isGranted
                        ? Icon(
                            Icons.check_circle_rounded,
                            color: p.income,
                            size: 22,
                          )
                        : Icon(
                            Icons.chevron_right_rounded,
                            color: p.muted,
                            size: 20,
                          ),
                    onTap: () =>
                        _handleContactPermissionTap(context, contactPerm),
                  ),
                ]),
                const SizedBox(height: 24),

                // ── Data & storage ─────────────────────────────────────────
                section(6, 'Data & storage', [
                  ListRowTile(
                    leading: iconBadge(
                      Icons.cloud_done_rounded,
                      const Color(0xFF0F766E),
                    ),
                    title: 'Backup & data',
                    subtitle: 'Backup, restore, export CSV/PDF, and import',
                    onTap: () =>
                        AppRoutes.push(context, const BackupRestoreScreen()),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.delete_outline_rounded,
                      const Color(0xFF64748B),
                    ),
                    title: 'Recently deleted',
                    subtitle: 'Restore deleted transactions',
                    onTap: () =>
                        AppRoutes.push(context, const RecentlyDeletedScreen()),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.storage_rounded,
                      const Color(0xFF0284C7),
                    ),
                    title: 'Local storage',
                    subtitle: storageSizeAsync.when(
                      data: (size) => 'Database & receipts · $size',
                      loading: () => 'Calculating storage usage…',
                      error: (_, __) => 'Stored offline on this device',
                    ),
                  ),
                ]),
                const SizedBox(height: 24),

                // ── Security & privacy ─────────────────────────────────────
                section(7, 'Security & privacy', [
                  ListRowTile(
                    leading: iconBadge(
                      Icons.fingerprint_rounded,
                      const Color(0xFF16A34A),
                    ),
                    title: 'Biometric lock',
                    subtitle: 'Ask for fingerprint, face or PIN on open',
                    trailing: toggle(
                      auth.isBiometricsEnabled,
                      (v) => _toggleBiometrics(context, v),
                    ),
                  ),
                  ListRowTile(
                    leading: iconBadge(
                      Icons.article_rounded,
                      const Color(0xFF64748B),
                    ),
                    title: 'Logs',
                    subtitle: 'View app activity and errors',
                    onTap: () => AppRoutes.push(context, const LogsScreen()),
                  ),
                ]),
                const SizedBox(height: 24),

                // ── About ──────────────────────────────────────────────────
                section(8, 'About', [
                  ListRowTile(
                    leading: iconBadge(
                      Icons.info_outline_rounded,
                      p.primary,
                    ),
                    title: 'About MyKhata',
                    subtitle: 'Version, privacy policy, and licenses',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        valuePill('v${AppConstants.appVersion}'),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: p.muted,
                        ),
                      ],
                    ),
                    onTap: () =>
                        AppRoutes.push(context, const AboutScreen()),
                  ),
                ]),
                const SizedBox(height: 28),

                // ── Danger zone (visually separated) ───────────────────────
                FadeSlideIn(
                  index: 9,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeader(title: 'Danger zone'),
                      Container(
                        decoration: BoxDecoration(
                          color: p.expense.withValues(
                            alpha: p.isDark ? 0.1 : 0.04,
                          ),
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          border: Border.all(
                            color: p.expense.withValues(alpha: 0.35),
                          ),
                        ),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  color: p.expense,
                                  size: 20,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Erases everything on this phone and starts MyKhata fresh. A safety backup is made automatically first; if that fails, nothing is deleted.',
                                    style: AppText.caption(p.muted),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            OutlinedButton.icon(
                              onPressed: () => _deleteAllData(context),
                              icon: const Icon(Icons.delete_forever_rounded),
                              label: const Text('Delete All Data'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.expense,
                                side: BorderSide(
                                  color: p.expense.withValues(alpha: 0.55),
                                ),
                                minimumSize: const Size.fromHeight(48),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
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
        ),
      ),
    );
  }
}
