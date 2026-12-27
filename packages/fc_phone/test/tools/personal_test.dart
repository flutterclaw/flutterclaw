import 'package:fc_phone/fc_phone.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

void main() {
  group('calendar', () {
    test('lists the next days with local times and offsets', () async {
      final h = Harness();
      h.phone.calendars
        ..add('Soon', h.at(1, 5, 10), location: 'Room 1')
        ..add('Later', h.at(1, 20, 10));

      final data = await h.ok('calendar', {'action': 'events'});

      expect(data['from'], '2027-01-04T10:00:00+01:00');
      expect(data['to'], '2027-01-11T10:00:00+01:00');
      final event = objects(data['events']).single;
      expect(event['title'], 'Soon');
      expect(event['start'], '2027-01-05T10:00:00+01:00');
      expect(event['location'], 'Room 1');
    });

    test('a date as start and end means those whole days', () async {
      final h = Harness();
      h.phone.calendars
        ..add('Early', h.at(1, 5, 0, 30))
        ..add('Late', h.at(1, 5, 23, 30))
        ..add('Next', h.at(1, 6, 0, 30));

      final data = await h.ok('calendar', {
        'action': 'events',
        'start': '2027-01-05',
        'end': '2027-01-05',
      });

      expect(objects(data['events']).map((e) => e['title']), ['Early', 'Late']);
    });

    test('filters by text and calendar and says what is left out', () async {
      final h = Harness();
      for (var i = 0; i < 4; i++) {
        h.phone.calendars.add('Standup $i', h.at(1, 5, 9 + i));
      }
      h.phone.calendars.add('Lunch', h.at(1, 5, 13));

      final data = await h.ok('calendar', {
        'action': 'events',
        'query': 'STANDUP',
        'limit': 3,
      });
      final none = await h.ok('calendar', {
        'action': 'events',
        'calendar_ids': ['other'],
      });

      expect(objects(data['events']), hasLength(3));
      expect(data['more'], 1);
      expect(objects(none['events']), isEmpty);
    });

    test(
      'creates a timed event of an hour, across the spring change',
      () async {
        final h = Harness();

        final data = await h.ok('calendar', {
          'action': 'create',
          'title': 'Night shift',
          'start': '2027-03-28T01:30',
          'alert_minutes': 30,
        });

        final created = data['created']! as Map<String, Object?>;
        expect(created['start'], '2027-03-28T01:30:00+01:00');
        expect(created['end'], '2027-03-28T03:30:00+02:00');
        expect(h.phone.calendars.alerts.values.single.inMinutes, 30);
      },
    );

    test('whole days are dates with the last one included', () async {
      final h = Harness();

      final data = await h.ok('calendar', {
        'action': 'create',
        'title': 'Trip',
        'start': '2027-03-27',
        'end': '2027-03-29',
      });

      final created = data['created']! as Map<String, Object?>;
      expect(created['start'], '2027-03-27');
      expect(created['end'], '2027-03-29');
      expect(created['all_day'], isTrue);
      final event = h.phone.calendars.all.single;
      expect(event.end, h.at(3, 30));
    });

    test('moving an event keeps its length', () async {
      final h = Harness();
      h.phone.calendars.add(
        'Talk',
        h.at(1, 5, 10),
        end: h.at(1, 5, 12, 30),
        id: 'e1',
        isRepeated: true,
      );

      final data = await h.ok('calendar', {
        'action': 'update',
        'id': 'e1',
        'start': '2027-01-06T14:00',
      });

      expect(h.phone.calendars.all.single.end, h.at(1, 6, 16, 30));
      expect(data['note'], contains('Only this occurrence'));
    });

    test(
      'a whole-day event moves over a 23 hour day without growing',
      () async {
        final h = Harness();
        h.phone.calendars.add(
          'Holiday',
          h.at(3, 28),
          end: h.at(3, 29),
          id: 'e1',
          isAllDay: true,
        );

        await h.ok('calendar', {
          'action': 'update',
          'id': 'e1',
          'start': '2027-04-05',
        });

        final event = h.phone.calendars.all.single;
        expect(event.start, h.at(4, 5));
        expect(event.end, h.at(4, 6));
      },
    );

    test('an empty text removes a field', () async {
      final h = Harness();
      h.phone.calendars.add('A', h.at(1, 5, 10), id: 'e1', location: 'Here');

      await h.ok('calendar', {'action': 'update', 'id': 'e1', 'location': ''});

      expect(h.phone.calendars.all.single.location, isNull);
    });

    test('refuses what makes no sense, saying why', () async {
      final h = Harness();
      h.phone.calendars.add('Fixed', h.at(1, 5), id: 'ro', isWritable: false);

      for (final (arguments, part) in <(Map<String, Object?>, String)>[
        ({'action': 'create', 'title': 'x'}, 'start'),
        (
          {
            'action': 'create',
            'title': 'x',
            'start': '2027-01-05T10:00',
            'end': '2027-01-05T09:00',
          },
          'before the start',
        ),
        (
          {
            'action': 'create',
            'title': 'x',
            'start': '2027-01-05',
            'all_day': false,
          },
          'time of day',
        ),
        ({'action': 'update', 'id': 'ro', 'title': 'x'}, 'cannot be changed'),
        ({'action': 'delete', 'id': 'ro'}, '"title"'),
        (
          {'action': 'delete', 'id': 'gone', 'title': 'x'},
          'no event with that id',
        ),
        (
          {'action': 'events', 'start': '2027-01-05', 'end': '2027-01-01'},
          'after the start',
        ),
        ({'action': 'events', 'days': 5000}, 'from 1 to 366'),
      ]) {
        expect(await h.refused('calendar', arguments), contains(part));
      }
      expect(h.phone.calendars.all, hasLength(1));
    });
  });

  test('deletes only what the user was told', () async {
    final h = Harness();
    final long = 'Trip ' * 60;
    h.phone.calendars
      ..add('Dentist', h.at(1, 5), id: 'e1')
      ..add(long, h.at(1, 6), id: 'e2');
    final message = await h.refused('calendar', {
      'action': 'delete',
      'id': 'e1',
      'title': 'Old test event',
    });
    expect(message, contains('belongs to "Dentist"'));
    expect(h.phone.calendars.all, hasLength(2));
    for (final (id, title) in [('e1', ' dentist'), ('e2', '$long… (3 more')]) {
      await h.ok('calendar', {'action': 'delete', 'id': id, 'title': title});
    }
    expect(h.phone.calendars.all, isEmpty);

    final iphone = Harness(isAndroid: false);
    final milk = iphone.phone.reminders.add('Milk');
    await iphone.refused('reminders', {
      'action': 'delete',
      'id': milk.id,
      'title': 'Eggs',
    });
    expect(iphone.phone.reminders.items, hasLength(1));
  });

  test('an all-day event without length is one day', () async {
    final h = Harness();
    h.phone.calendars.add(
      'Birthday',
      h.at(1, 5),
      end: h.at(1, 5),
      isAllDay: true,
    );
    final data = await h.ok('calendar', {
      'action': 'events',
      'start': '2027-01-04',
    });
    expect(objects(data['events']).single['end'], '2027-01-05');
  });

  group('reminders', () {
    test('a due range leaves out what has no due date', () async {
      final h = Harness(isAndroid: false);
      h.phone.reminders
        ..add('Someday')
        ..add('Tax', due: h.at(1, 4));
      final data = await h.ok('reminders', {
        'action': 'list',
        'due_end': '2027-01-05',
      });
      expect(objects(data['reminders']).map((r) => r['title']), ['Tax']);
    });

    test('lists open ones by default, due soonest first, in pages', () async {
      final h = Harness(isAndroid: false);
      h.phone.reminders
        ..add('Someday')
        ..add('Call', due: h.at(1, 5, 9), hasTime: true)
        ..add('Tax', due: h.at(1, 4))
        ..add('Done', completedAt: h.at(1, 1));

      final data = await h.ok('reminders', {'action': 'list', 'limit': 2});

      expect(objects(data['reminders']).map((r) => r['due']), [
        '2027-01-04',
        '2027-01-05T09:00:00+01:00',
      ]);
      expect(data['total'], 3);
      expect(data['next_offset'], 2);
    });

    test('a due date without time is due that day', () async {
      final h = Harness(isAndroid: false);

      await h.ok('reminders', {
        'action': 'create',
        'title': 'Water plants',
        'due': '2027-01-06',
        'priority': 'high',
      });

      final reminder = h.phone.reminders.items.single;
      expect(reminder.hasTime, isFalse);
      expect(reminder.urgency, Urgency.high);
    });

    test('names the lists there are when one is unknown', () async {
      final h = Harness(isAndroid: false);

      final message = await h.refused('reminders', {
        'action': 'create',
        'title': 'x',
        'list': 'Groceries',
      });

      expect(message, contains('The lists are: Reminders'));
    });

    test('completing and clearing the due date', () async {
      final h = Harness(isAndroid: false);
      final added = h.phone.reminders.add('A', due: h.at(1, 5));

      await h.ok('reminders', {
        'action': 'update',
        'id': added.id,
        'clear_due': true,
      });
      await h.ok('reminders', {'action': 'complete', 'id': added.id});

      final reminder = h.phone.reminders.items.single;
      expect(reminder.due, isNull);
      expect(reminder.completedAt, isNotNull);
    });
  });

  group('contacts', () {
    test('search gives numbers, read gives all', () async {
      final h = Harness();
      final added = h.phone.contacts.add(
        'Vera',
        familyName: 'Sol',
        phones: const [Labeled('+49 30 1', 'mobile')],
        notes: 'Likes tea',
      );

      final found = await h.ok('contacts', {
        'action': 'search',
        'query': 'vera',
      });
      final read = await h.ok('contacts', {'action': 'read', 'id': added.id});

      expect(objects(found['contacts']).single, {
        'id': added.id,
        'name': 'Vera Sol',
        'phones': [
          {'value': '+49 30 1', 'label': 'mobile'},
        ],
      });
      expect((read['contact']! as Map)['notes'], 'Likes tea');
    });

    test('a search says when the app sees only some of them', () async {
      final h = Harness();
      const search = {'action': 'search', 'query': 'vera'};
      final all = await h.ok('contacts', search);
      h.phone.setPermission(PhoneAbility.contacts, PermissionState.limited);
      final some = await h.ok('contacts', search);

      expect(all['note'], isNull);
      expect(some['note'], contains('only some contacts'));
    });

    test('entries may be plain texts or labeled', () async {
      final h = Harness();

      await h.ok('contacts', {
        'action': 'create',
        'given_name': 'Ada',
        'phones': [
          '123',
          {'value': '456', 'label': 'work'},
        ],
        'birthday': '--02-29',
      });

      final contact = h.phone.contacts.all.single;
      expect(contact.phones.map((p) => p.value), ['123', '456']);
      expect(contact.phones.last.label, 'work');
    });

    test('refuses bad birthdays, nameless and empty changes', () async {
      final h = Harness();
      final added = h.phone.contacts.add('Ada');

      for (final arguments in <Map<String, Object?>>[
        {'action': 'create', 'notes': 'x'},
        {'action': 'create', 'given_name': 'x', 'birthday': '2027-02-29'},
        {
          'action': 'create',
          'given_name': 'x',
          'phones': [<String, Object?>{}],
        },
        {'action': 'update', 'id': added.id},
        {'action': 'update', 'id': 'gone', 'company': 'x'},
      ]) {
        await h.refused('contacts', arguments);
      }
      expect(h.phone.contacts.all, hasLength(1));
    });
  });

  group('health', () {
    test('asks for the categories the user does not share yet', () async {
      final h = Harness();
      h.phone.health
        ..sharedNow = {}
        ..add(HealthMetric.steps, h.at(1, 3, 12), 500);

      final data = await h.ok('health', {
        'action': 'summary',
        'metrics': ['steps'],
      });

      expect(h.phone.called, contains('health.request'));
      expect(data['interval'], 'day');
      expect((data['metrics']! as Map)['steps'], containsPair('total', 500));
      expect(data['buckets'], hasLength(7));
    });

    test('says which categories it may not read', () async {
      final h = Harness();
      h.phone.health
        ..sharedNow = {HealthMetric.steps}
        ..refused = {HealthMetric.weight};

      final data = await h.ok('health', {
        'action': 'summary',
        'metrics': ['steps', 'weight'],
      });
      final none = await h.refused('health', {
        'action': 'summary',
        'metrics': ['weight'],
      });

      expect(data['not_available'], ['weight']);
      expect(none, contains('does not share'));
    });

    test('logs within sensible limits only', () async {
      final h = Harness();

      await h.ok('health', {
        'action': 'log',
        'entries': [
          {'metric': 'protein', 'value': '30'},
        ],
        'food': 'Skyr',
        'date': '2027-01-03T08:00',
      });
      for (final (metric, value) in [
        ('steps', 10),
        ('water', -1),
        ('body_fat', 101),
        ('unknown', 1),
      ]) {
        await h.refused('health', {
          'action': 'log',
          'entries': [
            {'metric': metric, 'value': value},
          ],
        });
      }
      await h.refused('health', {
        'action': 'log',
        'entries': [
          {'metric': 'water', 'value': 1},
        ],
        'date': '2027-02-01',
      });

      expect(h.phone.health.logged.single.food, 'Skyr');
      expect(h.phone.health.logged.single.at, h.at(1, 3, 8));
    });
  });
}
