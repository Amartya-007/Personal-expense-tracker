class AppConstants {
  static const String appName = 'MyKhata';

  // Payment methods offered across the app (add transaction, filters).
  static const List<String> paymentMethods = ['UPI', 'Cash', 'Debit Card'];

  // DB Pagination
  static const int defaultPageSize = 30;

  // Preferences Keys
  static const String prefDefaultUpiAccount = 'default_upi_account_id';
  static const String prefIsOnboardingComplete = 'is_onboarding_complete';
  static const String prefBiometricsEnabled = 'biometrics_enabled';
  static const String prefUserName = 'user_name';
  static const String prefAutoSmsDetection = 'auto_sms_detection';
  static const String prefAutoLocationCapture = 'auto_location_capture';
  static const String prefThemeMode = 'theme_mode';
  static const String prefHapticsEnabled = 'haptics_enabled';
  static const String prefPrivacyMode = 'privacy_mode_enabled';
  static const String prefSavedViews = 'saved_views_json';

  /// Local reminders before recurring payments are due (off by default).
  static const String prefRecurringRemindersEnabled =
      'recurring_reminders_enabled';
  static const bool defaultRecurringRemindersEnabled = false;

  /// Days before the due date that a reminder fires (1, 2 or 3).
  static const String prefReminderLeadDays = 'reminder_lead_days';
  static const int defaultReminderLeadDays = 1;

  // Database
  // BUG FIX: single source of truth for the DB file name used by both
  // DatabaseHelper and BackupService. The old backupDbFileName ('mykhata_backup.sqlite')
  // was misleading dead code that didn't match the actual file name.
  static const String dbFileName = 'mykhata.db';

  // App version shown in diagnostics (log export). Keep in sync with the
  // `version:` line in pubspec.yaml; there is no runtime package-info plugin.
  static const String appVersion = '1.0.0';

  // Logs
  /// Newest entries kept in the local log table; older ones are pruned.
  static const int maxLogEntries = 5000;

  /// The log table is pruned after this many new entries are written.
  static const int logTrimInterval = 200;

  /// Log entries written to SQLite per batch.
  static const int logWriteBatchSize = 50;

  /// Entries held in memory while the database is unavailable (opening,
  /// closing, being restored). The oldest are dropped beyond this.
  static const int maxPendingLogs = 500;

  /// Rows fetched per page in the Logs screen.
  static const int logPageSize = 50;

  // Backup
  static const String backupVersion = '1.0';
  static const String backupManifestFileName = 'manifest.json';
}
