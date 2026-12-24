import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import '../../core/logging/app_logger.dart';


class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _timeZonesInitialized = false;
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidInit);
      await _plugin.initialize(initSettings);
      _initialized = true;
    } catch (e) {
      await AppLogger.warning('Failed to initialize local notifications plugin', error: e);
    }
  }

  /// Lazily loads time zone rules once and sets the local zone for
  /// `zonedSchedule`. Safe to call multiple times; never blocks app launch.
  static void ensureTimeZonesInitialized() {
    if (_timeZonesInitialized) return;
    try {
      tz_data.initializeTimeZones();
      tz.setLocalLocation(_deviceLocation());
      _timeZonesInitialized = true;
    } catch (e) {
      AppLogger.warning('Time zone setup failed', error: e);
    }
  }

  /// The time zone whose current offset and abbreviation match the device.
  /// Dart exposes only the offset and abbreviation, not the IANA name, so the
  /// first zone with the same offset is used when no abbreviation matches.
  static tz.Location _deviceLocation() {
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
  }) async {
    await init();
    ensureTimeZonesInitialized();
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