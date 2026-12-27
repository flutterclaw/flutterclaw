import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

void main() {
  T decode<T extends DeviceOperation>(String name, [JsonMap a = const {}]) =>
      DeviceOperation.decode(name, a)! as T;

  test('knows the operations of the plugin and their grants', () {
    const range = {
      'start': '2026-12-27T09:00:00Z',
      'end': '2026-12-28T00:00:00+01:00',
    };
    for (final (name, arguments, grant, isWrite)
        in <(String, JsonMap, DeviceGrant, bool)>[
          ('calendar.events', range, DeviceGrant.readCalendar, false),
          (
            'calendar.create',
            {...range, 'title': 'x'},
            DeviceGrant.writeCalendar,
            true,
          ),
          ('reminders.list', {}, DeviceGrant.readReminders, false),
          (
            'reminders.create',
            {'title': 'x'},
            DeviceGrant.writeReminders,
            true,
          ),
          ('reminders.update', {'id': 'x'}, DeviceGrant.writeReminders, true),
          ('reminders.complete', {'id': 'x'}, DeviceGrant.writeReminders, true),
          ('health.summary', range, DeviceGrant.readHealth, false),
          (
            'health.log',
            {'entries': <Object>[]},
            DeviceGrant.writeHealth,
            true,
          ),
          ('location.current', {}, DeviceGrant.readLocation, false),
          ('contacts.search', {'query': 'a'}, DeviceGrant.readContacts, false),
          ('alarms.list', {}, DeviceGrant.manageAlarms, false),
          ('alarms.create', {'time': '07:00'}, DeviceGrant.manageAlarms, true),
          (
            'timers.start',
            {'duration_seconds': 60},
            DeviceGrant.manageAlarms,
            true,
          ),
          ('alarms.cancel', {'id': 'x'}, DeviceGrant.manageAlarms, true),
        ]) {
      final operation = DeviceOperation.decode(name, arguments)!;
      expect(operation.name, name);
      expect(operation.grant, grant, reason: name);
      expect(operation.isWrite, isWrite, reason: name);
    }
    expect(DeviceOperation.decode('camera.shoot', const {}), isNull);
  });

  test('tells dates from moments', () {
    final day = decode<CreateReminder>('reminders.create', {
      'title': 'x',
      'due_date': '2027-01-02',
    }).due!;
    expect(day.isAllDay, isTrue);
    expect((day.at.year, day.at.month, day.at.day), (2027, 1, 2));
    final moment = decode<CreateReminder>('reminders.create', {
      'title': 'x',
      'due': '2027-01-02T10:00:00+02:00',
    }).due!;
    expect(moment.isAllDay, isFalse);
    expect(moment.at.toUtc(), DateTime.utc(2027, 1, 2, 8));
  });

  test('all lists differ from no list', () {
    expect(decode<ReadReminders>('reminders.list').listIds, isNull);
    expect(
      decode<ReadReminders>('reminders.list', {'list_ids': <Object>[]}).listIds,
      isEmpty,
    );
  });

  test('reminders without a date are left out of a period', () {
    expect(decode<ReadReminders>('reminders.list').includeUndated, isTrue);
    expect(
      decode<ReadReminders>('reminders.list', {
        'due_end': '2027-01-01T00:00:00Z',
      }).includeUndated,
      isFalse,
    );
  });

  test('a wrong argument is refused by name', () {
    expect(
      () => DeviceOperation.decode('calendar.events', const {'start': 'soon'}),
      throwsA(isA<JsonShapeError>()),
    );
    expect(
      () => DeviceOperation.decode('health.log', const {
        'entries': [
          {'metric': 'mood', 'value': 1},
        ],
      }),
      throwsA(isA<JsonShapeError>()),
    );
  });

  group('answers', () {
    final start = DateTime.utc(2027, 1, 2, 10);

    test('have the fields the agent reads', () {
      expect(
        ReminderData(
          ReminderItem(
            id: 'r',
            title: 'Milk',
            due: ReminderDue.allDay(DateTime(2027, 1, 2)),
          ),
        ).toJson(),
        {
          'id': 'r',
          'title': 'Milk',
          'priority': 'none',
          'due_date': '2027-01-02',
          'all_day': true,
          'completed': false,
        },
      );
      expect(
        LocationData(
          latitude: 1,
          longitude: 2,
          accuracyMetres: 5,
          measuredAt: start,
        ).toJson(),
        {
          'latitude': 1.0,
          'longitude': 2.0,
          'accuracy': 5.0,
          'timestamp': '2027-01-02T10:00:00Z',
        },
      );
    });

    test('cut a long calendar and say so', () {
      final json = CalendarEventsData([
        for (var i = 0; i < 60; i++)
          CalendarEventItem(id: '$i', title: 'x', start: start, end: start),
      ]).toJson();
      expect(json['events'], hasLength(50));
      expect(json['truncated'], isTrue);
    });
  });

  test('a grant without content shares nothing', () {
    const sharing = DeviceSharing(
      deviceName: 'Phone',
      grants: {
        DeviceGrant.readCalendar,
        DeviceGrant.readContacts,
        DeviceGrant.writeHealth,
        DeviceGrant.readLocation,
      },
      loggableHealth: {HealthMetric.steps},
    );
    expect(sharing.effectiveGrants, {DeviceGrant.readLocation});
    expect(sharing.toWire('t')['grants'], ['location.read']);
  });
}
