import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:test/test.dart';

import 'support/lending_kit.dart';
import 'support/loans_kit.dart';

void main() {
  late LoansKit kit;
  late HermesBench hermes;

  Future<void> open({
    LendingRules? rules,
    bool isAndroid = false,
    bool isBerlin = false,
  }) async {
    kit = await LoansKit.create(
      isAndroid: isAndroid,
      rules: rules ?? everythingOn(),
      zone: isBerlin ? const Berlin() : LocalZone.system,
    );
    hermes = await HermesBench.open(kit);
  }

  Future<String> problem(String operation, JsonMap arguments) async {
    final answer = await hermes.ask(operation, arguments);
    expect(answer['status'], isNot('succeeded'));
    return answer.requireStr('error');
  }

  group('calendar', () {
    test('reads events', () async {
      await open();
      kit.phone.calendars.add(
        'Dentist',
        DateTime.utc(2027, 1, 5, 9),
        location: 'Main street',
        notes: 'Bring the card',
      );
      final data = await hermes.data('calendar.events', {
        'start': '2027-01-05T00:00:00Z',
        'end': '2027-01-06T00:00:00Z',
      });
      final event = data.objects('events').single;
      expect(event['title'], 'Dentist');
      expect(event['calendar_id'], 'cal-1');
      expect(event['calendar'], 'Personal');
      expect(event['location'], 'Main street');
      expect(event['notes'], 'Bring the card');
      expect(
        DateTime.parse(event.requireStr('start')).toUtc(),
        DateTime.utc(2027, 1, 5, 9),
      );
      expect(data.containsKey('truncated'), isFalse);
    });

    test('cuts at 50 events and long notes, and stays small enough', () async {
      await open();
      for (var i = 0; i < 60; i++) {
        kit.phone.calendars.add(
          'Event $i',
          DateTime.utc(2027, 1, 5, 0, i),
          notes: '\u{1F600}' * 9000,
        );
      }
      final data = await hermes.data('calendar.events', {
        'start': '2027-01-05T00:00:00Z',
        'end': '2027-01-06T00:00:00Z',
      });
      expect(data.objects('events'), hasLength(50));
      expect(data['truncated'], isTrue);
    });

    test('gives only calendars that are shared', () async {
      final rules = everythingOn();
      kit = await LoansKit.create(
        prepare: (phone) => phone.calendars.calendars.add(
          const PhoneCalendar(id: 'cal-2', title: 'Work'),
        ),
        rules: rules.withScope(const LendingScope(calendarIds: {'cal-2'})),
      );
      hermes = await HermesBench.open(kit);
      kit.phone.calendars
        ..add('Secret', DateTime.utc(2027, 1, 5, 9))
        ..add('Meeting', DateTime.utc(2027, 1, 5, 9), calendarId: 'cal-2');
      const day = {
        'start': '2027-01-05T00:00:00Z',
        'end': '2027-01-06T00:00:00Z',
      };
      final data = await hermes.data('calendar.events', day);
      expect(data.objects('events').single['title'], 'Meeting');
      expect(
        await problem('calendar.events', {
          ...day,
          'calendar_ids': ['cal-1'],
        }),
        contains('None of these calendars'),
      );
      expect(
        await problem('calendar.create', {
          'title': 'x',
          'start': '2027-01-05T10:00:00Z',
          'end': '2027-01-05T11:00:00Z',
          'calendar_id': 'cal-1',
        }),
        contains('cal-2 (Work)'),
      );
      expect(hermes.registered().object('scope')!['calendar_ids'], ['cal-2']);
    });

    test('refuses a range that is reversed or too long', () async {
      await open();
      expect(
        await problem('calendar.events', {
          'start': '2027-01-06T00:00:00Z',
          'end': '2027-01-05T00:00:00Z',
        }),
        contains('after'),
      );
      expect(
        await problem('calendar.events', {
          'start': '2027-01-01T00:00:00Z',
          'end': '2027-03-01T00:00:00Z',
        }),
        contains('31 days'),
      );
      expect(kit.phone.called, isNot(contains('calendars.events')));
    });

    test('creates in the default calendar, once per request', () async {
      await open();
      const event = {
        'title': 'Lunch',
        'start': '2027-01-05T12:00:00Z',
        'end': '2027-01-05T13:00:00Z',
        'notes': 'With Otto',
      };
      final first = await hermes.ask('calendar.create', event, 'same');
      final second = await hermes.ask('calendar.create', event, 'same');
      final made = kit.phone.calendars.all.single;
      expect(made.title, 'Lunch');
      expect(made.notes, 'With Otto');
      expect(first.object('data'), {'id': made.id});
      expect(second, first);
    });

    test('nonsense is told', () async {
      await open();
      expect(
        await problem('calendar.create', {
          'title': '  ',
          'start': '2027-01-05T12:00:00Z',
          'end': '2027-01-05T13:00:00Z',
        }),
        contains('title'),
      );
      expect(
        await problem('calendar.create', {
          'title': 'x' * 1001,
          'start': '2027-01-05T12:00:00Z',
          'end': '2027-01-05T13:00:00Z',
        }),
        contains('1000'),
      );
      expect(
        await problem('calendar.create', {
          'title': 'x',
          'start': '2027-01-05T12:00:00Z',
          'end': '2027-01-05T12:00:00Z',
        }),
        contains('after'),
      );
      expect(kit.phone.calendars.all, isEmpty);
    });
  });

  group('reminders', () {
    test('lists in pages', () async {
      await open();
      for (var i = 0; i < 5; i++) {
        kit.phone.reminders.add('Task $i', due: DateTime.utc(2027, 1, 5 + i));
      }
      final data = await hermes.data('reminders.list', {
        'limit': 2,
        'offset': 1,
      });
      expect(
        [for (final r in data.objects('reminders')) r['title']],
        ['Task 1', 'Task 2'],
      );
      expect(data['total'], 5);
      expect(data['next_offset'], 3);
      expect(data.objects('lists').single['default'], isTrue);
      final rest = await hermes.data('reminders.list', {'offset': 3});
      expect(rest.containsKey('next_offset'), isTrue);
      expect(rest['next_offset'], isNull);
    });

    test('completed ones reach back a year unless told otherwise', () async {
      await open();
      kit.phone.reminders
        ..add('Old', completedAt: DateTime.utc(2025))
        ..add('New', completedAt: DateTime.utc(2027));
      final data = await hermes.data('reminders.list', {'status': 'completed'});
      expect(data.objects('reminders').single['title'], 'New');
    });

    test('a due day is a day of the phone, also in summer time', () async {
      await open(isBerlin: true);
      final data = await hermes.data('reminders.create', {
        'title': 'Pay',
        'due_date': '2027-03-28',
        'priority': 'high',
        'notes': 'Rent',
      });
      expect(data['due_date'], '2027-03-28');
      expect(data['all_day'], isTrue);
      expect(data['priority'], 'high');
      final made = kit.phone.reminders.items.single;
      expect(made.due, DateTime.utc(2027, 3, 27, 23));
      expect(made.hasTime, isFalse);
    });

    test('changes only what is said', () async {
      await open();
      final reminder = kit.phone.reminders.add(
        'Pay',
        notes: 'Rent',
        due: DateTime.utc(2027, 1, 5, 9),
        hasTime: true,
      );
      var data = await hermes.data('reminders.update', {
        'id': reminder.id,
        'title': 'Pay now',
      });
      expect(data['title'], 'Pay now');
      expect(data['notes'], 'Rent');
      expect(data['due'], isNotNull);
      data = await hermes.data('reminders.update', {
        'id': reminder.id,
        'clear_due': true,
        'notes': '',
      });
      expect(data['due'], isNull);
      expect(data['notes'], isNull);
      data = await hermes.data('reminders.complete', {'id': reminder.id});
      expect(data['completed'], isTrue);
      data = await hermes.data('reminders.update', {
        'id': reminder.id,
        'completed': false,
      });
      expect(data['completed'], isFalse);
    });

    test('says what does not exist', () async {
      await open();
      expect(
        await problem('reminders.complete', {'id': 'gone'}),
        contains('no such reminder'),
      );
      expect(
        await problem('reminders.create', {'title': 'x', 'list': 'Shopping'}),
        contains('"Reminders"'),
      );
      expect(kit.phone.reminders.items, isEmpty);
    });

    test('the card shows which reminder an id means', () async {
      await open(rules: everythingOn(access: Access.ask));
      final reminder = kit.phone.reminders.add('Call the bank');
      hermes.send('reminders.complete', {'id': reminder.id});
      await settle();
      expect(kit.user.card.request.detail, 'Call the bank');
      expect(kit.user.card.request.borrower.agentId, 'default');
      kit.user.card.answer(LendingAnswer.once);
      await settle();
      expect(kit.phone.reminders.items.single.completedAt, isNotNull);
    });
  });

  group('health', () {
    test('sums what is shared and nothing else', () async {
      await open();
      kit.phone.health
        ..add(HealthMetric.steps, DateTime.utc(2027, 1, 3, 9), 4000)
        ..add(HealthMetric.heartRate, DateTime.utc(2027, 1, 3, 9), 60);
      final data = await hermes.data('health.summary', {
        'start': '2027-01-03T00:00:00Z',
        'end': '2027-01-04T00:00:00Z',
        'metrics': ['steps', 'heart_rate'],
      });
      expect(data.requireObject('metrics').keys, ['steps']);
      expect(
        await problem('health.summary', {
          'start': '2027-01-03T00:00:00Z',
          'end': '2027-01-04T00:00:00Z',
          'metrics': ['heart_rate'],
        }),
        contains('does not share'),
      );
    });

    test('the longest ranges with everything in them fit', () async {
      await open(
        rules: everythingOn().withScope(
          const LendingScope(healthMetrics: {...HealthMetric.values}),
        ),
      );
      final start = DateTime.utc(2027);
      for (final (interval, days, step) in const [
        ('hour', 4, Duration(hours: 1)),
        ('day', 92, Duration(days: 1)),
        ('week', 730, Duration(days: 7)),
      ]) {
        kit.phone.health.measured.clear();
        final end = start.add(Duration(days: days));
        for (final metric in HealthMetric.values) {
          for (var at = start; at.isBefore(end); at = at.add(step)) {
            kit.phone.health.add(metric, at, 12345.67, secondValue: 80.25);
          }
        }
        JsonMap range(DateTime end) => {
          'start': '${start.toIso8601String().substring(0, 19)}Z',
          'end': '${end.toIso8601String().substring(0, 19)}Z',
          'interval': interval,
        };
        final data = await hermes.data('health.summary', range(end));
        expect(data.objects('buckets').length, greaterThan(90));
        expect(
          await problem(
            'health.summary',
            range(end.add(const Duration(days: 9))),
          ),
          contains('too long'),
        );
      }
    });

    test('a range that cannot be read is no question for the user', () async {
      await open(rules: everythingOn(access: Access.ask));
      expect(
        await problem('health.summary', {
          'start': '2027-01-01T00:00:00Z',
          'end': '2027-02-01T00:00:00Z',
          'interval': 'hour',
        }),
        contains('too long'),
      );
      expect(kit.user.cards, isEmpty);
    });

    test('asks the system once, and not from the background', () async {
      await open();
      kit.phone.health
        ..sharedNow = {}
        ..refused = {...HealthMetric.values};
      kit.phone.isOnScreen = false;
      const range = {
        'start': '2027-01-03T00:00:00Z',
        'end': '2027-01-04T00:00:00Z',
      };
      expect(await problem('health.summary', range), contains('open'));
      expect(kit.phone.called, isNot(contains('health.request')));
      kit.phone.isOnScreen = true;
      await hermes.ask('health.summary', range);
      await hermes.ask('health.summary', range);
      expect(
        kit.phone.called.where((name) => name == 'health.request'),
        hasLength(1),
      );
    });

    test('logs what may be logged', () async {
      await open();
      await hermes.data('health.log', {
        'entries': [
          {'metric': 'water', 'value': 250},
        ],
        'food': 'Tea',
      });
      final logged = kit.phone.health.logged.single;
      expect(logged.entries.single.value, 250);
      expect(logged.food, 'Tea');
      expect(
        await problem('health.log', {
          'entries': [
            {'metric': 'caffeine', 'value': 80},
          ],
        }),
        contains('caffeine'),
      );
      for (final entries in [
        <Object?>[],
        [
          {'metric': 'water', 'value': -1},
        ],
        [
          for (var i = 0; i < 21; i++) {'metric': 'water', 'value': 1},
        ],
      ]) {
        await problem('health.log', {'entries': entries});
      }
      await problem('health.log', {
        'entries': [
          {'metric': 'water', 'value': 1},
        ],
        'date': '2020-01-01T00:00:00Z',
      });
      expect(kit.phone.health.logged, hasLength(1));
    });
  });

  group('place and people', () {
    test('gives the exact place or a rough one', () async {
      await open();
      var data = await hermes.data('location.current');
      expect(data['latitude'], 52.520008);
      expect(data['accuracy'], 8);
      await kit.setRules(
        everythingOn().withScope(const LendingScope(isPlacePrecise: false)),
      );
      data = await hermes.data('location.current');
      expect(data['latitude'], isNot(52.520008));
      expect(data['latitude'], closeTo(52.52, 0.02));
      expect(data['accuracy'], 2000);
      expect(data.containsKey('altitude'), isFalse);
      expect(kit.phone.calls.last.arguments['isPrecise'], isFalse);
    });

    test('says when there is no position', () async {
      await open();
      kit.phone.locator.place = null;
      expect(await problem('location.current', {}), contains('position'));
    });

    test('gives only the fields that are shared', () async {
      await open();
      kit.phone.contacts.add(
        'Ann',
        familyName: 'Lee',
        phones: const [Labeled('+1 555 0100', 'mobile')],
        emails: const [Labeled('ann@example.org')],
        birthday: '--02-29',
      );
      var data = await hermes.data('contacts.search', {'query': 'ann'});
      expect(data.objects('contacts').single, {
        'name': 'Ann Lee',
        'phone': ['+1 555 0100'],
        'email': ['ann@example.org'],
      });
      data = await hermes.data('contacts.search', {
        'query': 'ann',
        'fields': ['email', 'birthday'],
      });
      expect(data.objects('contacts').single, {
        'name': 'Ann Lee',
        'email': ['ann@example.org'],
      });
      expect(await problem('contacts.search', {'query': ' '}), isNotEmpty);
    });
  });

  group('alarms', () {
    test('belong to the agent that set them', () async {
      await open();
      kit.loans.setAgents('studio', {'default', 'work'});
      await hermes.shareAll();
      await kit.phone.clock.startTimer(const Duration(minutes: 9));
      final made = await hermes.data('alarms.create', {
        'time': '07:30',
        'weekdays': ['monday', 'friday'],
        'label': 'Up',
      });
      final alarm = (await hermes.data('alarms.list')).objects('alarms').single;
      expect(alarm['id'], made['id']);
      expect(alarm['time'], '07:30');
      expect(alarm['weekdays'], ['monday', 'friday']);
      expect(alarm['label'], 'Up');
      expect(alarm['kind'], 'alarm');
      expect(
        await problem('alarms.cancel', {'id': kit.phone.clock.all.first.id}),
        contains('not set'),
      );
      await hermes.data('alarms.cancel', {'id': alarm['id']});
      expect(kit.phone.clock.all, hasLength(1));
      expect((await hermes.data('alarms.list')).objects('alarms'), isEmpty);
    });

    test('a timer', () async {
      await open();
      final data = await hermes.data('timers.start', {
        'duration_seconds': 90,
        'label': 'Tea',
      });
      expect(
        DateTime.parse(data.requireStr('fires_at')).toUtc(),
        kit.clock.now().add(const Duration(seconds: 90)),
      );
      await problem('timers.start', {'duration_seconds': 0});
      await problem('timers.start', {'duration_seconds': 90000});
      expect(kit.phone.clock.all, hasLength(1));
    });

    test('nonsense is told', () async {
      await open();
      for (final arguments in [
        <String, Object?>{},
        {'at': '2027-01-05T07:00:00Z', 'time': '07:00'},
        {'at': '2020-01-05T07:00:00Z'},
        {'time': '24:00'},
        {'time': '7:00'},
        {
          'time': '07:00',
          'weekdays': ['someday'],
        },
        {
          'at': '2027-01-05T07:00:00Z',
          'weekdays': ['monday'],
        },
      ]) {
        await problem('alarms.create', arguments);
      }
      expect(kit.phone.clock.all, isEmpty);
    });

    test('Android sets them and cannot tell more', () async {
      await open(isAndroid: true);
      expect(await hermes.data('alarms.create', {'time': '07:30'}), {
        'status': 'done',
      });
      final answer = await hermes.ask('alarms.list');
      expect(answer['status'], 'unavailable');
      expect(answer['error'], contains('does not tell'));
      // There are no reminders to share either.
      expect(
        hermes.registered().strings('grants'),
        isNot(contains('reminders.read')),
      );
      expect((await hermes.ask('reminders.list'))['status'], 'unavailable');
    });
  });
}
