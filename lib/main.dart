import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'core/constants/app_constants.dart';
import 'core/database/database_helper.dart';
import 'core/logging/app_logger.dart';
import 'core/logging/log_category.dart';
import 'core/theme/app_haptics.dart';
import 'core/theme/app_theme.dart';
import 'presentation/providers/auth_provider.dart';
import 'presentation/providers/settings_providers.dart';
import 'presentation/providers/sms_review_providers.dart';
import 'presentation/screens/lock/auth_guard.dart';
import 'presentation/screens/main/main_navigation_screen.dart';
import 'presentation/screens/onboarding/onboarding_screen.dart';
import 'presentation/screens/startup/startup_error_screen.dart';
import 'services/notifications/notification_service.dart';
import 'services/sms/sms_parser_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    AppLogger.error('Flutter framework error', error: details.exception, stackTrace: details.stack);
  };

  await runZonedGuarded(
    () async {
      try {
        await NotificationService.init();
      } catch (e, st) {
        await AppLogger.error(
          'NotificationService.init failed',
          error: e,
          stackTrace: st,
          category: LogCategory.app,
        );
      }

      try {
        _initTimeZones();
      } catch (e, st) {
        await AppLogger.error(
          'Time zone setup failed',
          error: e,
          stackTrace: st,
          category: LogCategory.app,
        );
      }

      AppLogger.info(
        'App started',
        category: LogCategory.app,
        details: 'version ${AppConstants.appVersion}',
      );

      await _openDatabaseThenRun();
    },
    (error, stack) {
      AppLogger.error('Uncaught async error', error: error, stackTrace: stack, category: LogCategory.app);
    },
  );
}

/// Loads time zone rules and sets the local zone, for reminders scheduled
/// with `zonedSchedule`.
void _initTimeZones() {
  tz_data.initializeTimeZones();
  tz.setLocalLocation(_deviceLocation());
}

/// The time zone whose current offset and abbreviation match the device.
/// Dart exposes only the offset and abbreviation, not the IANA name, so the
/// first zone with the same offset is used when no abbreviation matches.
tz.Location _deviceLocation() {
  final now = DateTime.now();
  final offset = now.timeZoneOffset.inMilliseconds;
  tz.Location? sameOffset;
  for (final location in tz.timeZoneDatabase.locations.values) {
    final zone = location.timeZone(now.millisecondsSinceEpoch);
    if (zone.offset != offset) continue;
    if (zone.abbreviation == now.timeZoneName) return location;
    sameOffset ??= location;
  }
  return sameOffset ?? tz.UTC;
}

/// Opens the database before the app starts. A database written by a newer
/// app version, or one that stays locked, shows [StartupErrorApp] and
/// changes nothing. Other open failures are logged by [DatabaseHelper] and
/// the app starts as before; its screens show their own error states.
Future<void> _openDatabaseThenRun() async {
  try {
    await DatabaseHelper.instance.database;
  } on DatabaseDowngradeException catch (e) {
    runApp(StartupErrorApp(error: e));
    return;
  } on DatabaseLockedException catch (e) {
    runApp(StartupErrorApp(error: e, onRetry: _openDatabaseThenRun));
    return;
  } catch (_) {}

  final prefs = await SharedPreferences.getInstance();
  final bool isOnboardingComplete =
      prefs.getBool(AppConstants.prefIsOnboardingComplete) ?? false;
  AppHaptics.enabled = prefs.getBool(AppConstants.prefHapticsEnabled) ?? true;

  runApp(
    ProviderScope(
      child: MyKhataApp(isOnboardingComplete: isOnboardingComplete),
    ),
  );
}

class MyKhataApp extends ConsumerStatefulWidget {
  final bool isOnboardingComplete;

  const MyKhataApp({super.key, required this.isOnboardingComplete});

  @override
  ConsumerState<MyKhataApp> createState() => _MyKhataAppState();
}

class _MyKhataAppState extends ConsumerState<MyKhataApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// While locked, the system back button must not pop screens that are
  /// hidden behind the lock screen; it leaves the app instead.
  @override
  Future<bool> didPopRoute() async {
    final auth = ref.read(authProvider);
    if (!auth.isReady || !auth.isUnlocked) {
      await SystemNavigator.pop();
      return true;
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(authProvider.notifier).handleAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      SmsParserService().processPendingMessages().then((count) {
        if (count > 0) {
          ref.invalidate(smsQueueProvider('detected'));
        }
      }).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      // The lock gate wraps the whole navigator so it covers every screen.
      builder: (context, child) => AuthGuard(
        blockWhileLoading: widget.isOnboardingComplete,
        child: child ?? const SizedBox.shrink(),
      ),
      home: widget.isOnboardingComplete
          ? const MainNavigationScreen()
          : const OnboardingScreen(),
    );
  }
}
