import 'package:device_calendar_plus/device_calendar_plus.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/personal/calendar_store.dart';
import 'package:flutterclaw/device/personal/calendars.dart';
import 'package:flutterclaw/device/personal/event_dates.dart';

Event _event(
  String id, {
  required DateTime start,
  required DateTime end,
  String title = 'Lunch',
  String calendarId = 'home',
  bool isAllDay = false,
}) => Event(
  eventId: id,
  instanceId: id,
  calendarId: calendarId,
  title: title,
  startDate: start,
  endDate: end,
  isAllDay: isAllDay,
  availability: EventAvailability.busy,
  status: EventStatus.confirmed,
  isRecurring: false,
);

final class _Store implements CalendarStore {
  List<Calendar> all = const [
    Calendar(id: 'read', name: 'Holidays', readOnly: true),
    Calendar(id: 'home', name: 'Home', readOnly: false),
    Calendar(id: 'work', name: 'Work', readOnly: false, isPrimary: true),
    Calendar(id: 'gone', name: 'Old', readOnly: false, hidden: true),
  ];
  final stored = <String, Event>{};
  final queries = <({DateTime from, DateTime to, List<String> ids})>[];
  EventFields? written;
  Exception? error;
  Exception? readError;

  void _check() {
    if (error case final error?) throw error;
  }

  @override
  Future<List<Calendar>> calendars() async {
    _check();
    return all;
  }

  @override
  Future<List<Event>> events(
    DateTime start,
    DateTime end,
    List<String> ids,
  ) async {
    queries.add((from: start, to: end, ids: ids));
    return stored.values.toList();
  }

  @override
  Future<Event?> event(String instanceId) async {
    if (readError case final error?) throw error;
    return stored[instanceId];
  }

  @override
  Future<String> create(
    EventFields fields, {
    required String calendarId,
  }) async {
    _check();
    written = fields;
    return 'new';
  }

  @override
  Future<void> update(String instanceId, EventFields fields) async {
    written = fields;
  }

  @override
  Future<void> delete(String instanceId) async => stored.remove(instanceId);
}

void main() {
  late _Store store;

  setUp(() => store = _Store());

  DeviceCalendars calendars({bool android = true}) => DeviceCalendars(
    store: store,
    isAndroid: android,
    abilities: {PhoneAbility.calendar},
  );

  test('hidden calendars are not listed and the primary is default', () async {
    final list = await calendars().list();
    expect(list.map((c) => c.id), ['read', 'home', 'work']);
    expect(list.singleWhere((c) => c.isDefault).id, 'work');
    expect(list.first.isWritable, isFalse);
  });

  test('events are cut to the time asked and sorted', () async {
    store.stored.addAll({
      'b': _event(
        'b',
        start: DateTime(2027, 3, 2, 12),
        end: DateTime(2027, 3, 2, 13),
      ),
      'a': _event(
        'a',
        start: DateTime(2027, 3, 2, 9),
        end: DateTime(2027, 3, 2, 10),
      ),
      'before': _event(
        'before',
        start: DateTime(2027, 3, 1, 9),
        end: DateTime(2027, 3, 1, 10),
      ),
    });
    final found = await calendars().events(
      from: DateTime(2027, 3, 2),
      to: DateTime(2027, 3, 3),
    );
    expect(found.map((e) => e.id), ['a', 'b']);
    // Android is told which calendars, so that hidden ones stay out.
    expect(store.queries.single.ids, ['read', 'home', 'work']);
  });

  test('an event without a length counts where it begins', () async {
    final noon = DateTime(2027, 3, 2, 12);
    store.stored['a'] = _event('a', start: noon, end: noon);
    final found = await calendars().events(
      from: noon,
      to: DateTime(2027, 3, 3),
    );
    expect(found.single.id, 'a');
  });

  test('iOS creates a whole day with its last day, Android after it', () async {
    for (final android in [true, false]) {
      await calendars(android: android).create(
        EventDraft(
          title: 'Trip',
          isAllDay: true,
          start: DateTime(2027, 3, 2, 15),
          end: DateTime(2027, 3, 4),
        ),
      );
      expect(store.written!.start, DateTime(2027, 3, 2));
      expect(store.written!.end, DateTime(2027, 3, android ? 4 : 3));
    }
  });

  test('a timed event lasts an hour unless told otherwise', () async {
    final made = await calendars().create(
      EventDraft(title: ' Call ', start: DateTime(2027, 3, 2, 9)),
    );
    expect(made.calendarId, 'work');
    expect(made.title, 'Call');
    expect(made.end, DateTime(2027, 3, 2, 10));
  });

  test('a created event is no failure when it cannot be read back', () async {
    store.readError = const DeviceCalendarException(
      errorCode: DeviceCalendarError.operationFailed,
      message: 'busy',
    );
    final created = await calendars().create(
      EventDraft(title: 'Lunch', start: DateTime(2027, 3, 2, 12)),
    );
    expect((created.id, created.title), ('new', 'Lunch'));
  });

  test('what cannot be written is refused', () async {
    await expectLater(
      calendars().create(
        EventDraft(title: 'x', calendarId: 'read', start: DateTime(2027)),
      ),
      throwsA(isA<PhoneFailed>()),
    );
    await expectLater(
      calendars().create(
        EventDraft(title: 'x', start: DateTime(2027, 2), end: DateTime(2027)),
      ),
      throwsA(isA<PhoneFailed>()),
    );
    await expectLater(
      calendars().delete('nothing'),
      throwsA(isA<PhoneFailed>()),
    );
  });

  test('moving keeps the length', () async {
    store.stored['a'] = _event(
      'a',
      start: DateTime(2027, 3, 2, 9),
      end: DateTime(2027, 3, 2, 10, 30),
    );
    final moved = await calendars().update(
      'a',
      EventDraft(start: DateTime(2027, 3, 5, 14)),
    );
    expect(moved.end, DateTime(2027, 3, 5, 15, 30));
    expect(store.written!.isAllDay, isFalse);
  });

  test('the plugin refusing becomes the right error', () async {
    store.error = const DeviceCalendarException(
      errorCode: DeviceCalendarError.permissionDenied,
      message: 'm',
    );
    await expectLater(
      calendars().list(),
      throwsA(
        isA<PhoneUnavailable>().having(
          (e) => e.obstacle,
          'obstacle',
          Obstacle.notAllowed,
        ),
      ),
    );
  });

  test('days are counted by the calendar', () {
    expect(
      allDayEnd(DateTime(2027, 3, 2), DateTime(2027, 3, 2)),
      DateTime(2027, 3, 3),
    );
    expect(
      allDayEnd(DateTime(2027, 3, 2), DateTime(2027, 3, 3, 23, 59)),
      DateTime(2027, 3, 4),
    );
    expect(dayBefore(DateTime(2027, 3)), DateTime(2027, 2, 28));
    expect(daysBetween(DateTime(2027, 3, 27), DateTime(2027, 3, 29)), 2);
  });
}
