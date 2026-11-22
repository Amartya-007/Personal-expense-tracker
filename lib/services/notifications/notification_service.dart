import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import '../../core/logging/app_logger.dart';


class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidInit);
      await _plugin.initialize(initSettings);
    } catch (e) {
      await AppLogger.warning('Failed to initialize local notifications plugin', error: e);
    }
  }

  static Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    try {
      const androidDetails = AndroidNotificationDetails(
        'mykhata_channel',
        'MyKhata Notifications',
        channelDescription: 'Notifications for budget alerts and recurring payment reminders',
        importance: Importance.high,
        priority: Priority.high,
      );
      const details = NotificationDetails(android: androidDetails);
      await _plugin.show(id, title, body, details, payload: payload);
    } catch (e) {
      await AppLogger.warning('Failed to show notification', error: e);
    }
  }

  static const AndroidNotificationDetails _reminderDetails = AndroidNotificationDetails(
    'mykhata_reminders',
    'Recurring payment reminders',
    channelDescription: 'Reminders before a recurring payment is due',
    importance: Importance.high,
    priority: Priority.high,
  );

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Whether the user has allowed notifications for this app (true when the
  /// platform cannot say).
  static Future<bool> areEnabled() async {
    try {
      return await _android?.areNotificationsEnabled() ?? true;
    } catch (_) {
      return false;
    }
  }

  /// Asks for the Android notification permission. Resolves to whether it is
  /// granted afterwards.
  static Future<bool> requestPermission() async {
    try {
      return await _android?.requestNotificationsPermission() ?? true;
    } catch (e) {
      await AppLogger.warning('Notification permission request failed', error: e);
      return false;
    }
  }

  /// Schedules (or, for the same [id], replaces) a notification at [when].
  /// Inexact scheduling, so no exact-alarm permission is needed.
  static Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    required String payload,
  }) {
    return _plugin.zonedSchedule(
      id,
      title,
      body,
      tz.TZDateTime.from(when, tz.local),
      const NotificationDetails(android: _reminderDetails),
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
  }

  static Future<void> cancel(int id) => _plugin.cancel(id);

  /// Pending scheduled notifications as (id, payload).
  static Future<List<({int id, String? payload})>> pending() async {
    final list = await _plugin.pendingNotificationRequests();
    return [for (final r in list) (id: r.id, payload: r.payload)];
  }
}