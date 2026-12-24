import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/data/models/recurring_payment_model.dart';
import 'package:mykhata/services/notifications/reminder_scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBackend implements ReminderBackend {
  bool enabled = true;
  final Map<int, String> scheduled = {};
  final List<({int id, String? payload})> existing = [];

  @override
  Future<bool> areEnabled() async => enabled;

  @override
  Future<bool> requestPermission() async => enabled;

  @override
  Future<List<({int id, String? payload})>> pending() async => [
    ...existing,
    for (final e in scheduled.entries) (id: e.key, payload: e.value),
  ];

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    required String payload,
  }) async => scheduled[id] = payload;

  @override
  Future<void> cancel(int id) async {
    scheduled.remove(id);
    existing.removeWhere((e) => e.id == id);
  }
}

RecurringPaymentModel _rule(String id, DateTime due, {bool active = true}) => RecurringPaymentModel(
  id: id,
  name: 'Rent $id',
  amount: 500,
  categoryId: 'c',
  accountId: 'a',
  paymentMethod: 'UPI',
  frequency: 'monthly',
  nextDueDate: due,
  isActive: active,
  createdAt: DateTime(2024),
);

void main() {
  final now = DateTime(2024, 6, 10, 8);
  final due = DateTime(2024, 6, 20);

  Future<void> prefs({bool on = true, int lead = 1}) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefRecurringRemindersEnabled: on,
      AppConstants.prefReminderLeadDays: lead,
    });
  }

  test('ids are stable and differ per rule', () {
    expect(ReminderScheduler.notificationId('abc'), ReminderScheduler.notificationId('abc'));
    expect(ReminderScheduler.notificationId('abc'), isNot(ReminderScheduler.notificationId('abd')));
    expect(ReminderScheduler.notificationId('abc'), greaterThanOrEqualTo(0));
  });

  test('reminder is at 09:00, lead days before the due date', () {
    expect(ReminderScheduler.reminderTime(_rule('r', due), 2, now), DateTime(2024, 6, 18, 9));
    expect(ReminderScheduler.reminderTime(_rule('r', due, active: false), 2, now), isNull);
    expect(ReminderScheduler.reminderTime(_rule('r', DateTime(2024, 6, 10)), 1, now), isNull);
  });

  test('syncing twice leaves one reminder per rule', () async {
    await prefs();
    final backend = _FakeBackend();
    final rules = [_rule('r1', due), _rule('r2', due)];
    await ReminderScheduler.sync(rules, backend: backend, now: now);
    await ReminderScheduler.sync(rules, backend: backend, now: now);
    expect(backend.scheduled, hasLength(2));
  });

  test('a deleted rule loses its reminder, other notifications are untouched', () async {
    await prefs();
    final backend = _FakeBackend()..existing.add((id: 7, payload: null));
    await ReminderScheduler.sync([_rule('r1', due), _rule('r2', due)], backend: backend, now: now);
    await ReminderScheduler.sync([_rule('r1', due)], backend: backend, now: now);
    expect(backend.scheduled.keys, [ReminderScheduler.notificationId('r1')]);
    expect(backend.existing.map((e) => e.id), [7]);
  });

  test('turning the setting off, or denied permission, cancels everything', () async {
    final backend = _FakeBackend();
    await prefs();
    await ReminderScheduler.sync([_rule('r1', due)], backend: backend, now: now);
    expect(backend.scheduled, hasLength(1));

    await prefs(on: false);
    await ReminderScheduler.sync([_rule('r1', due)], backend: backend, now: now);
    expect(backend.scheduled, isEmpty);

    await prefs();
    await ReminderScheduler.sync([_rule('r1', due)], backend: backend, now: now);
    backend.enabled = false;
    await ReminderScheduler.sync([_rule('r1', due)], backend: backend, now: now);
    expect(backend.scheduled, isEmpty);
  });
}
