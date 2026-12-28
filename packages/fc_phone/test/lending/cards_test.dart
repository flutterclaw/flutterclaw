import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart'
    show CapabilityFailed, DeviceOperation;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'support/lending_kit.dart';
import 'support/loans_kit.dart';
import 'support/node_bench.dart';

/// What a card says has to be what happens after a yes, also when something
/// changes while the user reads it.
void main() {
  const lunch = {
    'title': 'Lunch',
    'start': '2027-01-05T12:00:00Z',
    'end': '2027-01-05T13:00:00Z',
  };

  void addWork(FakePhone phone) {
    phone.calendars.calendars.add(
      const PhoneCalendar(id: 'cal-2', title: 'Work'),
    );
    phone.reminders.all.add(
      const ReminderList(id: 'list-2', title: 'Shared with Otto'),
    );
  }

  group('Hermes', () {
    late LoansKit kit;
    late HermesBench hermes;

    Future<void> open({
      Access access = Access.ask,
      LocalZone zone = LocalZone.system,
    }) async {
      kit = await LoansKit.create(
        rules: everythingOn(access: access),
        prepare: addWork,
        zone: zone,
      );
      hermes = await HermesBench.open(kit);
    }

    Future<LendingRequest> cardFor(String operation, JsonMap arguments) async {
      hermes.send(operation, arguments);
      await settle();
      return kit.user.card.request;
    }

    test('names the calendar and the list something goes to', () async {
      await open();
      expect((await cardFor('calendar.create', lunch)).detail, contains('→ '));
      kit.user.card.answer(LendingAnswer.refuse);
      await settle();
      final event = await cardFor('calendar.create', {
        ...lunch,
        'calendar_id': 'cal-2',
      });
      expect(event.detail, 'Lunch\n→ Work');
      // The id decides, so a nicer name beside it must not be what is shown.
      final reminder = await cardFor('reminders.create', {
        'title': 'Eggs',
        'list_id': 'list-2',
        'list': 'Private',
        'priority': 'high',
      });
      expect(reminder.detail, 'Eggs\n→ Shared with Otto\nPriority: high');
    });

    test('tells what an update removes', () async {
      await open();
      final added = kit.phone.reminders.add(
        'Milk',
        notes: 'Oat',
        due: DateTime.utc(2027, 1, 6),
      );
      final request = await cardFor('reminders.update', {
        'id': added.id,
        'notes': '',
        'clear_due': true,
      });
      expect(
        request.detail,
        '"Milk":\nThe due date is removed\nNotes: removed',
      );
    });

    test('a due day on the card is a day of the phone', () async {
      await open(zone: const Berlin());
      final request = await cardFor('reminders.create', {
        'title': 'Tax',
        'due_date': '2027-07-01',
      });
      expect(
        request.from!.isAtSameMomentAs(DateTime.utc(2027, 6, 30, 22)),
        isTrue,
      );
    });

    test('adds nothing to a calendar the card did not name', () async {
      await open();
      final id = hermes.send('calendar.create', lunch);
      await settle();
      final before = kit.phone.calendars.calendars.toList();
      kit.phone.calendars.calendars
        ..clear()
        ..addAll([
          for (final it in before)
            PhoneCalendar(
              id: it.id,
              title: it.title,
              isDefault: it.id == 'cal-2',
            ),
        ]);
      kit.user.card.answer(LendingAnswer.once);
      await settle();
      expect(hermes.answerTo(id)!['error'], contains('has changed'));
      expect(kit.phone.calendars.all, isEmpty);
    });

    test('does not ask about what is not shared', () async {
      await open();
      final health = await hermes.ask('health.summary', {
        'start': '2027-01-01T00:00:00Z',
        'end': '2027-01-02T00:00:00Z',
        'metrics': ['heart_rate'],
      });
      expect(health['error'], contains('does not share'));
      final log = await hermes.ask('health.log', {
        'entries': [
          {'metric': 'caffeine', 'value': 80},
        ],
      });
      expect(log['error'], contains('may not log caffeine'));
      expect(kit.user.cards, isEmpty);
      final request = await cardFor('health.summary', {
        'start': '2027-01-01T00:00:00Z',
        'end': '2027-01-02T00:00:00Z',
        'metrics': ['heart_rate', 'steps'],
      });
      expect(request.detail, 'Steps');
    });

    test('two unknown ids are two questions', () async {
      kit = await LoansKit.create(
        rules: everythingOn(access: Access.ask),
        prepare: (phone) => phone.setPermission(
          PhoneAbility.reminders,
          PermissionState.notAsked,
        ),
      );
      hermes = await HermesBench.open(kit);
      hermes
        ..send('reminders.complete', {'id': 'a'})
        ..send('reminders.complete', {'id': 'b'});
      await settle();
      expect(kit.user.card.request.detail, 'a');
      kit.user.card.answer(LendingAnswer.refuse);
      await settle();
      expect(kit.user.cards, hasLength(2));
      expect(kit.user.card.request.detail, 'b');
    });

    test('nothing is written once the request is withdrawn', () async {
      await open(access: Access.on);
      final held = kit.phone.hold('calendars.list');
      final cancel = CancelToken();
      final loan = kit.hermes;
      final work = loan.capabilities.execute(
        DeviceOperation.decode('calendar.create', lunch)!,
        loan.sharing.values.first,
        cancel,
        begin: () async {},
      );
      await settle();
      cancel.cancel();
      held.complete();
      await expectLater(work, throwsA(isA<CancelledException>()));
      expect(kit.phone.calendars.all, isEmpty);
    });

    // Whoever restarts in between must know that nothing was done yet.
    test('a change begins after the yes, and not when that fails', () async {
      await open();
      final steps = <String>[];
      Future<Object?> create({bool isDiskFull = false}) {
        final loan = kit.hermes;
        return loan.capabilities.execute(
          DeviceOperation.decode('calendar.create', lunch)!,
          loan.sharing.values.first,
          CancelToken.never,
          begin: () async {
            steps.add('begin with ${kit.phone.calendars.all.length}');
            if (isDiskFull) throw const CapabilityFailed('Disk full');
          },
        );
      }

      final work = create();
      await settle();
      expect(kit.user.cards, hasLength(1));
      expect(steps, isEmpty);
      kit.user.card.answer(LendingAnswer.once);
      await work;
      expect(steps, ['begin with 0']);
      expect(kit.phone.calendars.all, hasLength(1));

      kit.user.reflex = LendingAnswer.once;
      await expectLater(
        create(isDiskFull: true),
        throwsA(isA<CapabilityFailed>()),
      );
      expect(kit.phone.calendars.all, hasLength(1));
    });

    test('an alarm is not set for a moment that has passed', () async {
      await open();
      final id = hermes.send('alarms.create', {
        'at': kit.clock.now().add(const Duration(minutes: 1)).toIso8601String(),
      });
      await settle();
      kit.clock.advance(const Duration(minutes: 2));
      kit.user.card.answer(LendingAnswer.once);
      await settle();
      expect(hermes.answerTo(id)!['error'], contains('has passed'));
      expect(kit.phone.called, isNot(contains('clock.set')));
    });

    test('a page of long texts is shorter instead of too large', () async {
      await open(access: Access.on);
      for (var i = 0; i < 100; i++) {
        kit.phone.reminders.add('\u00e9' * 1000);
        if (i < 50) {
          kit.phone.calendars.add(
            '\u00e9' * 300,
            DateTime.utc(2027, 1, 5, 0, i),
            location: '\u00e9' * 300,
          );
        }
      }
      final reminders = await hermes.data('reminders.list', {'limit': 100});
      final count = reminders.objects('reminders').length;
      expect(count, inInclusiveRange(10, 30));
      expect(reminders['next_offset'], count);
      final events = await hermes.data('calendar.events', {
        'start': '2027-01-05T00:00:00Z',
        'end': '2027-01-06T00:00:00Z',
      });
      expect(events.objects('events').length, inInclusiveRange(20, 49));
      expect(events['truncated'], isTrue);
    });
  });

  group('OpenClaw', () {
    late LoansKit kit;
    late NodeBench node;

    Future<void> open({bool isAndroid = false}) async {
      kit = await LoansKit.create(
        isAndroid: isAndroid,
        rules: everythingOn(access: Access.ask),
        prepare: isAndroid ? null : addWork,
      );
      node = await NodeBench.open(kit);
    }

    Future<String?> cardFor(String command, JsonMap params) async {
      final shown = kit.user.cards.length;
      node.send(command, params);
      await until(() => kit.user.cards.length > shown);
      return kit.user.card.request.detail;
    }

    test('names the calendar, the list and the camera', () async {
      await open();
      expect(
        await cardFor('calendar.add', {
          'title': 'Lunch',
          'startISO': '2027-01-05T12:00:00Z',
          'endISO': '2027-01-05T13:00:00Z',
          'calendarId': 'cal-2',
        }),
        'Lunch\n→ Work',
      );
      expect(
        await cardFor('reminders.add', {
          'title': 'Eggs',
          'listId': 'list-2',
          'listName': 'Private',
        }),
        'Eggs\n→ Shared with Otto',
      );
      expect(
        await cardFor('camera.snap', {'facing': 'front', 'deviceId': 'back'}),
        'With the back camera',
      );
      kit.user.card.answer(LendingAnswer.refuse);
      expect(await cardFor('camera.snap', {}), 'With the front camera');
      kit.user.card.answer(LendingAnswer.refuse);
      expect(
        await cardFor('camera.clip', {'durationMs': 5000}),
        'With the front camera\n5 s\nWith sound',
      );
    });

    test('a reply goes only to whom the card named', () async {
      await open(isAndroid: true);
      final posted = kit.phone.notifications;
      final notice = posted.add('Chat', title: 'Ann', canReply: true);
      final id = node.send('notifications.actions', {
        'key': notice.key,
        'action': 'reply',
        'replyText': 'I love you',
      });
      await until(() => kit.user.cards.isNotEmpty);
      expect(kit.user.card.request.detail, 'Chat\nAnn\n→ I love you');
      posted.posted
        ..clear()
        ..add(
          PostedNotice(
            key: notice.key,
            app: 'Chat',
            title: 'The boss',
            postedAt: kit.clock.now(),
            canReply: true,
          ),
        );
      kit.user.card.answer(LendingAnswer.once);
      await until(() => node.results.containsKey(id));
      expect(node.results[id]!['ok'], isFalse);
      expect(posted.replies, isEmpty);
    });
  });
}
