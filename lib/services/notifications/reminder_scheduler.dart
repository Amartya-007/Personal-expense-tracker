import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/currency_formatter.dart';
import '../../data/models/recurring_payment_model.dart';
import 'notification_service.dart';

/// What [ReminderScheduler] needs from the platform. The default talks to
/// [NotificationService]; tests pass a fake.
abstract class ReminderBackend {
  Future<bool> areEnabled();
  Future<bool> requestPermission();
  Future<List<({int id, String? payload})>> pending();
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    required String payload,
  });
  Future<void> cancel(int id);
}

class _NotificationBackend implements ReminderBackend {
  const _NotificationBackend();

  @override
  Future<bool> areEnabled() => NotificationService.areEnabled();

  @override
  Future<bool> requestPermission() => NotificationService.requestPermission();

  @override
  Future<List<({int id, String? payload})>> pending() => NotificationService.pending();

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    required String payload,
  }) => NotificationService.schedule(id: id, title: title, body: body, when: when, payload: payload);

  @override
  Future<void> cancel(int id) => NotificationService.cancel(id);
}

/// Local reminders for recurring payments: one notification per active rule,
/// [leadDays] before the due date at 09:00 local time.
///
/// Reminders are opt-in (off by default). [sync] makes the scheduled set match
/// the rules exactly: it replaces a rule's reminder (same stable id, so never a
/// duplicate), and cancels reminders of deleted or inactive rules, or all of
/// them when the setting is off or notifications are not allowed. It is safe to
/// call after every change and at app start, and never throws.
class ReminderScheduler {
  ReminderScheduler._();

  static const String payloadPrefix = 'recurring:';
  static const int reminderHour = 9;

  /// Stable across app runs (String.hashCode is not): FNV-1a, 31 bits.
  static int notificationId(String recurringId) {
    var hash = 0x811c9dc5;
    for (final unit in recurringId.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash & 0x7fffffff;
  }

  /// When the reminder for [rule] should fire, or null if there is nothing to
  /// schedule (inactive rule, or that moment has already passed).
  static DateTime? reminderTime(RecurringPaymentModel rule, int leadDays, DateTime now) {
    if (!rule.isActive) return null;
    final due = rule.nextDueDate;
    final when = DateTime(due.year, due.month, due.day - leadDays, reminderHour);
    return when.isAfter(now) ? when : null;
  }

  /// Asks for the notification permission. Call when the user turns reminders
  /// on; resolves to whether reminders can be shown.
  static Future<bool> requestPermission({ReminderBackend backend = const _NotificationBackend()}) =>
      backend.requestPermission();

  static Future<void> sync(
    List<RecurringPaymentModel> rules, {
    ReminderBackend backend = const _NotificationBackend(),
    DateTime? now,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled =
          prefs.getBool(AppConstants.prefRecurringRemindersEnabled) ?? AppConstants.defaultRecurringRemindersEnabled;
      final leadDays = (prefs.getInt(AppConstants.prefReminderLeadDays) ?? AppConstants.defaultReminderLeadDays).clamp(
        1,
        3,
      );

      final wanted = <int, ({RecurringPaymentModel rule, DateTime when})>{};
      if (enabled && await backend.areEnabled()) {
        final n = now ?? DateTime.now();
        for (final rule in rules) {
          final when = reminderTime(rule, leadDays, n);
          if (when != null) wanted[notificationId(rule.id)] = (rule: rule, when: when);
        }
      }

      for (final p in await backend.pending()) {
        if ((p.payload ?? '').startsWith(payloadPrefix) && !wanted.containsKey(p.id)) {
          await backend.cancel(p.id);
        }
      }

      final dateFormat = DateFormat('d MMM');
      for (final entry in wanted.entries) {
        final rule = entry.value.rule;
        await backend.schedule(
          id: entry.key,
          title: '${rule.name} is due soon',
          body: 'Due ${dateFormat.format(rule.nextDueDate)} · ${CurrencyFormatter.format(rule.amount)}',
          when: entry.value.when,
          payload: '$payloadPrefix${rule.id}',
        );
      }
    } catch (e) {
      await AppLogger.warning('Recurring reminders could not be updated', category: LogCategory.settings, error: e);
    }
  }
}
