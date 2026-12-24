import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/theme/app_haptics.dart';

/// Preloaded [SharedPreferences] instance injected from `main()` so settings
/// providers initialize synchronously on the first frame without redundant
/// async plugin calls. Falls back to `SharedPreferences.getInstance()` in
/// tests that do not override it.
final sharedPreferencesProvider = Provider<SharedPreferences?>((ref) => null);

final defaultUpiAccountProvider =
    StateNotifierProvider<DefaultUpiNotifier, String?>((ref) {
      return DefaultUpiNotifier(prefs: ref.watch(sharedPreferencesProvider));
    });

class DefaultUpiNotifier extends StateNotifier<String?> {
  final SharedPreferences? _prefs;

  DefaultUpiNotifier({SharedPreferences? prefs})
    : _prefs = prefs,
      super(prefs?.getString(AppConstants.prefDefaultUpiAccount)) {
    if (_prefs == null) load();
  }

  Future<void> load() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    if (!mounted) return;
    state = prefs.getString(AppConstants.prefDefaultUpiAccount);
  }

  Future<void> setDefaultUpiAccount(String accountId) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefDefaultUpiAccount, accountId);
    if (!mounted) return;
    state = accountId;
  }
}

final themeModeProvider = StateNotifierProvider<ThemeModeNotifier, ThemeMode>((
  ref,
) {
  return ThemeModeNotifier(prefs: ref.watch(sharedPreferencesProvider));
});

class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  final SharedPreferences? _prefs;

  static ThemeMode _parse(String? modeStr) {
    if (modeStr == 'dark') return ThemeMode.dark;
    return ThemeMode.light;
  }

  ThemeModeNotifier({SharedPreferences? prefs})
    : _prefs = prefs,
      super(_parse(prefs?.getString(AppConstants.prefThemeMode))) {
    if (_prefs == null) load();
  }

  Future<void> load() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    if (!mounted) return;
    state = _parse(prefs.getString(AppConstants.prefThemeMode));
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    state = mode;
    await prefs.setString(AppConstants.prefThemeMode, mode.name);
  }
}

final userNameProvider = StateNotifierProvider<UserNameNotifier, String>((ref) {
  return UserNameNotifier(prefs: ref.watch(sharedPreferencesProvider));
});

/// The user's display name. Empty until they set one (onboarding or
/// Settings); it used to default to a hardcoded developer name.
class UserNameNotifier extends StateNotifier<String> {
  final SharedPreferences? _prefs;

  UserNameNotifier({SharedPreferences? prefs})
    : _prefs = prefs,
      super(prefs?.getString(AppConstants.prefUserName) ?? '') {
    if (_prefs == null) load();
  }

  Future<void> load() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    if (!mounted) return;
    state = prefs.getString(AppConstants.prefUserName) ?? '';
  }

  Future<void> setUserName(String name) async {
    final trimmed = name.trim();
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefUserName, trimmed);
    if (!mounted) return;
    state = trimmed;
  }
}

/// A persisted on/off preference.
class BoolPrefNotifier extends StateNotifier<bool> {
  final String _key;
  final SharedPreferences? _prefs;

  BoolPrefNotifier(
    this._key, {
    bool defaultValue = true,
    SharedPreferences? prefs,
  }) : _prefs = prefs,
       super(prefs?.getBool(_key) ?? defaultValue) {
    if (_prefs == null) _load();
  }

  Future<void> _load() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    if (!mounted) return;
    state = prefs.getBool(_key) ?? state;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
    AppLogger.info(
      'Setting changed',
      category: LogCategory.settings,
      details: '$_key: ${value ? 'on' : 'off'}',
    );
  }
}

/// Auto-detect bank SMS into the review queue.
final autoSmsDetectionProvider = StateNotifierProvider<BoolPrefNotifier, bool>((
  ref,
) {
  return BoolPrefNotifier(
    AppConstants.prefAutoSmsDetection,
    prefs: ref.watch(sharedPreferencesProvider),
  );
});

/// Save the current location with a transaction when it is saved.
final autoLocationCaptureProvider =
    StateNotifierProvider<BoolPrefNotifier, bool>((ref) {
      return BoolPrefNotifier(
        AppConstants.prefAutoLocationCapture,
        prefs: ref.watch(sharedPreferencesProvider),
      );
    });

/// Local reminders before recurring payments are due.
final recurringRemindersProvider =
    StateNotifierProvider<BoolPrefNotifier, bool>((ref) {
      return BoolPrefNotifier(
        AppConstants.prefRecurringRemindersEnabled,
        defaultValue: AppConstants.defaultRecurringRemindersEnabled,
        prefs: ref.watch(sharedPreferencesProvider),
      );
    });

/// How many days before the due date a reminder fires (1, 2 or 3).
final reminderLeadDaysProvider =
    StateNotifierProvider<ReminderLeadDaysNotifier, int>(
      (ref) => ReminderLeadDaysNotifier(
        prefs: ref.watch(sharedPreferencesProvider),
      ),
    );

class ReminderLeadDaysNotifier extends StateNotifier<int> {
  final SharedPreferences? _prefs;

  ReminderLeadDaysNotifier({SharedPreferences? prefs})
    : _prefs = prefs,
      super(
        (prefs?.getInt(AppConstants.prefReminderLeadDays) ??
                AppConstants.defaultReminderLeadDays)
            .clamp(1, 3),
      ) {
    if (_prefs == null) _load();
  }

  Future<void> _load() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    if (!mounted) return;
    state = (prefs.getInt(AppConstants.prefReminderLeadDays) ?? state).clamp(
      1,
      3,
    );
  }

  Future<void> set(int days) async {
    final value = days.clamp(1, 3);
    state = value;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setInt(AppConstants.prefReminderLeadDays, value);
  }
}

final mainTabProvider = StateProvider<int>((ref) => 0);

final hapticsEnabledProvider = StateNotifierProvider<HapticsNotifier, bool>(
  (ref) => HapticsNotifier(prefs: ref.watch(sharedPreferencesProvider)),
);

/// Privacy mode (hide sensitive amounts across screens).
final privacyModeProvider = StateNotifierProvider<BoolPrefNotifier, bool>((
  ref,
) {
  return BoolPrefNotifier(
    AppConstants.prefPrivacyMode,
    defaultValue: false,
    prefs: ref.watch(sharedPreferencesProvider),
  );
});

/// Haptic feedback on/off. Mirrors the value into [AppHaptics.enabled], which
/// the shared widgets read, so a change takes effect everywhere at once.
class HapticsNotifier extends StateNotifier<bool> {
  final SharedPreferences? _prefs;

  HapticsNotifier({SharedPreferences? prefs})
    : _prefs = prefs,
      super(prefs?.getBool(AppConstants.prefHapticsEnabled) ?? AppHaptics.enabled) {
    if (_prefs != null) {
      AppHaptics.enabled = state;
    } else {
      load();
    }
  }

  Future<void> load() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    final value = prefs.getBool(AppConstants.prefHapticsEnabled) ?? true;
    AppHaptics.enabled = value;
    if (mounted) state = value;
  }

  Future<void> setEnabled(bool value) async {
    AppHaptics.enabled = value;
    state = value;
    // Let the person feel what they just switched on.
    AppHaptics.select();
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setBool(AppConstants.prefHapticsEnabled, value);
  }
}
