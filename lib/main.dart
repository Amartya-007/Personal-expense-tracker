import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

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
  final startupWatch = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();

  // Strictly offline-first: never stall startup or attempt HTTP calls to
  // download fonts on launch.
  GoogleFonts.config.allowRuntimeFetching = false;

  FlutterError.onError = (details) {
    AppLogger.error(
      'Flutter framework error',
      error: details.exception,
      stackTrace: details.stack,
    );
  };

  await runZonedGuarded(
    () async {
      final dbWatch = Stopwatch()..start();
      final dbFuture = _initDatabaseSafe().whenComplete(dbWatch.stop);

      final prefsWatch = Stopwatch()..start();
      final prefsFuture = SharedPreferences.getInstance().whenComplete(
        prefsWatch.stop,
      );

      final dbResult = await dbFuture;
      if (dbResult is DatabaseDowngradeException) {
        runApp(StartupErrorApp(error: dbResult));
        return;
      }
      if (dbResult is DatabaseLockedException) {
        runApp(StartupErrorApp(error: dbResult, onRetry: main));
        return;
      }
      if (dbResult is! Database) {
        runApp(
          StartupErrorApp(
            error:
                dbResult ??
                StateError('Database initialization returned no database.'),
            onRetry: main,
          ),
        );
        return;
      }

      late final SharedPreferences prefs;
      try {
        prefs = await prefsFuture;
      } catch (error) {
        runApp(StartupErrorApp(error: error, onRetry: main));
        return;
      }

      final bool isOnboardingComplete =
          prefs.getBool(AppConstants.prefIsOnboardingComplete) ?? false;
      AppHaptics.enabled =
          prefs.getBool(AppConstants.prefHapticsEnabled) ?? true;

      final preFrameMs = startupWatch.elapsedMilliseconds;

      runApp(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MyKhataApp(isOnboardingComplete: isOnboardingComplete),
        ),
      );

      // Defer non-essential platform/plugin initialization until after the
      // first frame has been rendered so cold start stays fast.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        startupWatch.stop();
        AppLogger.info(
          'App started',
          category: LogCategory.app,
          details:
              'v${AppConstants.appVersion}, preFrame=${preFrameMs}ms, '
              'firstFrame=${startupWatch.elapsedMilliseconds}ms, '
              'db=${dbWatch.elapsedMilliseconds}ms, '
              'prefs=${prefsWatch.elapsedMilliseconds}ms',
        );
        unawaited(
          NotificationService.init().catchError((e, st) {
            AppLogger.error(
              'NotificationService.init failed',
              error: e,
              stackTrace: st,
              category: LogCategory.app,
            );
          }),
        );
      });
    },
    (error, stack) {
      AppLogger.error(
        'Uncaught async error',
        error: error,
        stackTrace: stack,
        category: LogCategory.app,
      );
    },
  );
}

Future<Object?> _initDatabaseSafe() async {
  try {
    return await DatabaseHelper.instance.database;
  } catch (e) {
    return e;
  }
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
      SmsParserService()
          .processPendingMessages()
          .then((count) {
            if (count > 0) {
              ref.invalidate(smsQueueProvider('detected'));
            }
          })
          .catchError((_) {});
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
