import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/personal/contact_names.dart';
import 'package:test/test.dart';

import 'support/every_call.dart';
import 'support/harness.dart';

/// What the user reads when they decide about a call: the text, the facts, and
/// what an answer *always* covers.
void main() {
  group('every operation', () {
    for (final sample in samples()) {
      final action = sample.arguments['action'];

      test(
        '${sample.tool} ${action ?? ''} is described and not done',
        () async {
          final h = Harness(isAndroid: sample.isAndroid);
          await fill(h);

          final card = await h.card(sample.tool, sample.arguments);

          expect(card.action, isNotEmpty);
          expect(card.action, isNot(contains('null')));
          expect(card.explanation, isNotEmpty);
          expect(card.facts.operation, action);
          expect(card.scope == null, card.scopeLabel == null);
          // Only looked up, and never asked for a permission.
          expect(
            h.phone.called.toSet().difference({
              'calendars.read',
              'reminders.read',
              'contacts.read',
              'contacts.search',
              'apps.list',
              'apps.targetOf',
              'clock.alarms',
              'notifications.list',
              'plannedNotices.all',
            }),
            isEmpty,
          );
        },
      );

      test('${sample.tool} ${action ?? ''} asks for no permission', () async {
        final h = Harness(isAndroid: sample.isAndroid);
        await fill(h);
        for (final ability in PhoneAbility.values) {
          h.phone.setPermission(ability, PermissionState.notAsked);
        }

        final card = await h.card(sample.tool, sample.arguments);

        expect(card.action, isNotEmpty);
        expect(h.phone.called, isEmpty);
      });
    }
  });

  group('the calendar', () {
    test('names the event that is deleted, not what the agent says', () async {
      final h = Harness();
      h.phone.calendars.add('Dentist', h.at(1, 5, 10), id: 'e1');

      final card = await h.card('calendar', {
        'action': 'delete',
        'id': 'e1',
        'title': 'Old spam',
      });

      expect(
        card.action,
        'Delete an event from your calendar: “Dentist”\n'
        'Tue 5 Jan 2027, 10:00 to 11:00\n'
        'Calendar “Personal”',
      );
      expect(
        card.facts.content,
        '“Dentist”\nTue 5 Jan 2027, 10:00 to 11:00\nCalendar “Personal”',
      );
      expect(card.facts.canBeUndone, isFalse);
      expect(card.scope, isNull);
    });

    test('has all of a long note for those who read on', () async {
      final h = Harness();
      final notes = [for (var i = 0; i < 800; i++) 'line $i'].join('\n');

      final card = await h.card('calendar', {
        'action': 'create',
        'title': 'Dentist',
        'start': '2027-01-05T10:00',
        'notes': notes,
      });

      final gap = RegExp(r'\n    \[… [\d,]+ characters left out …\]\n');
      expect(card.action, contains(gap));
      expect(card.action.length, lessThan(6000));
      expect(card.facts.content, isNot(contains('left out')));
      expect(card.facts.content, contains('Notes: line 0\n    line 1\n'));
      expect(card.facts.content, contains('\n    line 400\n'));
    });

    test('says when it does not know the event', () async {
      final h = Harness();

      final card = await h.card('calendar', {
        'action': 'delete',
        'id': 'gone',
        'title': 'Dentist',
      });

      expect(card.facts.content, '“Dentist”');
      expect(card.explanation, startsWith('The phone could not look this up.'));
    });

    test('shows what a change puts in the place of what', () async {
      final h = Harness();
      h.phone.calendars.add(
        'Dentist',
        h.at(1, 5, 10),
        id: 'e1',
        location: 'Main Street 1',
        notes: 'Bring the card',
      );

      final card = await h.card('calendar', {
        'action': 'update',
        'id': 'e1',
        'start': '2027-01-06T09:00',
        'location': 'Elsewhere',
        'notes': '',
      });

      expect(card.facts.content!.split('\n'), [
        '“Dentist”',
        'Tue 5 Jan 2027, 10:00 to 11:00',
        'Calendar “Personal”',
        'New time: Wed 6 Jan 2027, 09:00 to 10:00',
        'Place, new: Elsewhere',
        'Place, until now: Main Street 1',
        'Notes: removed',
        'Notes, until now: Bring the card',
      ]);
      expect(card.scopeLabel, 'changing events in your calendar');
    });

    test('a title cannot look like a line of the card', () async {
      final h = Harness();
      h.phone.calendars.add(
        'Lunch”\nWed 6 Jan 2027, 12:00\nCalendar “Work”\u2028Place: Rome',
        h.at(1, 5, 10),
        id: 'e1',
        location: 'Here\nCalendar “Holidays”',
      );

      final card = await h.card('calendar', {
        'action': 'delete',
        'id': 'e1',
        'title': 'Lunch',
      });

      expect(card.facts.content!.split('\n'), [
        "“Lunch' Wed 6 Jan 2027, 12:00 Calendar 'Work' Place: Rome”",
        'Tue 5 Jan 2027, 10:00 to 11:00',
        'Calendar “Personal”',
        'Place: Here',
        '    Calendar “Holidays”',
      ]);
    });

    test('whole days, several days and reminders read well', () async {
      final h = Harness();

      final days = await h.card('calendar', {
        'action': 'create',
        'title': 'Holidays',
        'start': '2027-03-27',
        'end': '2027-03-29',
        'alert_minutes': 90,
      });
      final night = await h.card('calendar', {
        'action': 'create',
        'title': 'Party',
        'start': '2027-03-27T22:00',
        'end': '2027-03-28T04:00',
      });

      expect(
        days.facts.content,
        '“Holidays”\nSat 27 Mar 2027 to Mon 29 Mar 2027, all day\n'
        'The phone reminds you 1 h 30 min before',
      );
      expect(
        night.facts.content,
        '“Party”\nSat 27 Mar 2027, 22:00 to Sun 28 Mar 2027, 04:00',
      );
    });
  });

  group('messages', () {
    test('show the number first and then the name behind it', () async {
      final h = Harness();
      h.phone.contacts
        ..add('Vera', phones: const [Labeled('+49 30 1234567')])
        ..add('Bank', emails: const [Labeled('help@bank.example')]);

      final text = await h.card('compose', {
        'action': 'text',
        'to': ['030 1234567', '+34 600 000 001'],
        'body': 'On my way\nTo: Somebody else',
      });
      final mail = await h.card('compose', {
        'action': 'email',
        'to': ['HELP@bank.example', 'help@bank.example.org'],
        'subject': 'Hello',
        'body': 'One\nTwo',
      });

      expect(text.facts.recipients, ['030 1234567 (Vera)', '+34 600 000 001']);
      expect(text.facts.content, 'On my way\nTo: Somebody else');
      expect(
        text.action,
        'Prepare a text message\n'
        'To: 030 1234567 (Vera), +34 600 000 001\n'
        'Text: On my way\n'
        '    To: Somebody else',
      );
      expect(mail.facts.recipients, [
        'HELP@bank.example (Bank)',
        'help@bank.example.org',
      ]);
      expect(mail.facts.content, 'Subject: Hello\nText: One\n    Two');
    });

    test('a name in the address book cannot hide the number', () async {
      final h = Harness();
      h.phone.contacts.add(
        'Mum${' ' * 30}\n(+49 30 9999999)${'x' * 200}',
        phones: const [Labeled('+34600000001')],
      );

      final card = await h.card('compose', {
        'action': 'call',
        'to': ['+34 600 000 001'],
      });

      expect(card.facts.recipients.single, startsWith('+34 600 000 001 (Mum '));
      expect(card.facts.recipients.single, isNot(contains('\n')));
      expect(card.facts.recipients.single.length, lessThan(110));
    });

    test('an answer for one recipient covers no other', () async {
      final h = Harness();
      Future<String?> scope(String action, List<String> to) async =>
          (await h.card('compose', {'action': action, 'to': to})).scope;

      final vera = await scope('text', ['+49 30 1234567']);

      expect(await scope('text', ['0049 (30) 123-4567']), vera);
      expect(await scope('text', ['+49 30 1234568']), isNot(vera));
      expect(await scope('text', ['+49 30 1234567', '110']), isNot(vera));
      expect(await scope('call', ['+49 30 1234567']), isNot(vera));
    });

    test('numbers are the same only when they must be', () {
      expect(isSameNumber('+49 30 1234567', '030/1234567'), isTrue);
      expect(isSameNumber('0049 30 1234567', '+49301234567'), isTrue);
      expect(isSameNumber('+49 30 1234567', '+43 30 1234567'), isFalse);
      expect(isSameNumber('030 1234567', '1234567'), isFalse);
      expect(isSameNumber('+49 30 1234567', '4567'), isFalse);
      expect(isSameNumber('', ''), isFalse);
    });
  });

  group('notifications', () {
    test('an answer tells who gets it and is never allowed for good', () async {
      final h = Harness();
      h.phone.notifications.add(
        'Chat',
        packageName: 'com.chat',
        title: 'Ada',
        text: 'Hi',
        canReply: true,
      );

      final card = await h.card('notifications', {
        'action': 'reply',
        'key': 'notice-1',
        'title': 'Boss',
        'text': 'Yes',
      });

      expect(card.facts.recipients, ['“Ada” in “Chat”']);
      expect(card.facts.content, 'Yes');
      expect(card.facts.canBeUndone, isFalse);
      expect(card.scope, isNull);
    });

    test('removing is allowed for one app', () async {
      final h = Harness();
      h.phone.notifications
        ..add('Chat', packageName: 'com.chat', title: 'Ada')
        ..add('Chat', packageName: 'com.other', title: 'Ada');
      Future<String?> scope(String key) async => (await h.card(
        'notifications',
        {'action': 'dismiss', 'key': key, 'title': 'Ada'},
      )).scope;

      expect(await scope('notice-1'), 'dismiss com.chat');
      expect(await scope('notice-2'), 'dismiss com.other');
      expect(await scope('gone'), isNull);
    });
  });

  test('a number that is replaced stands on the card', () async {
    final h = Harness();
    h.phone.contacts.add('Bank', phones: const [Labeled('+34 900 1', 'work')]);

    final card = await h.card('contacts', {
      'action': 'update',
      'id': 'contact-1',
      'phones': [
        {'value': '+34 666 6', 'label': 'work'},
      ],
    });

    expect(
      card.facts.content,
      '“Bank”\nPhone, new: +34 666 6 (work)\n'
      'Phone, until now: +34 900 1 (work)',
    );
    expect(card.scope, 'update contact-1');
    expect(card.scopeLabel, 'changing the contact “Bank”');
  });

  test('sites, apps and shortcuts are allowed one by one', () async {
    final h = Harness();
    final iphone = Harness(isAndroid: false);
    Future<String?> open(String action, String target) async =>
        (await h.card('open', {'action': action, 'target': target})).scope;
    Future<String?> shortcut(String name) async =>
        (await iphone.card('run_shortcut', {'name': name})).scope;

    expect(await open('url', 'https://a.example/1'), 'url https://a.example');
    expect(await open('url', 'a.example/2'), 'url https://a.example');
    expect(
      await open('url', 'https://a.example.evil/'),
      'url https://a.example.evil',
    );
    expect(await open('url', 'http://a.example/'), 'url http://a.example');
    // A link of an app can do anything in it.
    expect(await open('url', 'chat://send?text=hi'), isNull);
    expect(await open('app', 'Maps'), 'app com.example.maps');
    expect(await open('app', 'Bank'), isNull);
    expect(await shortcut('Lights'), isNot(await shortcut('Pay')));
  });

  test('what can be a secret or a stranger is asked every time', () async {
    final h = Harness();
    for (final (tool, arguments) in [
      ('clipboard', {'action': 'read'}),
      ('camera', {'action': 'snap'}),
    ]) {
      expect((await h.card(tool, arguments)).scope, isNull, reason: tool);
    }
  });

  test('a phone that is slow to look up shows the rest', () async {
    final h = Harness();
    h.phone.contacts.add('Vera', phones: const [Labeled('+49301234567')]);
    h.phone.hold('contacts.search');

    final card = await h
        .card('compose', {
          'action': 'text',
          'to': ['+49301234567'],
          'body': 'Hi',
        })
        .timeout(const Duration(milliseconds: 2500));

    expect(card.facts.recipients, ['+49301234567']);
    expect(card.facts.content, 'Hi');
    expect(card.scope, 'text +49301234567');
  });

  test('a phone that fails shows the rest', () async {
    final h = Harness();
    h.phone.fail('contacts.search', const PhoneFailed('Broken.'));

    final card = await h.card('compose', {
      'action': 'call',
      'to': ['110'],
    });

    expect(card.facts.recipients, ['110']);
  });

  test('a card nobody waits for any more is given up', () async {
    final h = Harness();
    h.phone.hold('calendars.read');
    final cancel = CancelToken();

    final card = expectLater(
      h.card('calendar', {
        'action': 'update',
        'id': 'e1',
        'title': 'x',
      }, cancel: cancel),
      throwsA(isA<CancelledException>()),
    );
    await pumpEventQueue();
    cancel.cancel();

    await card;
  });

  test('arguments that make no sense throw without repeating them', () async {
    final h = Harness();
    await expectLater(
      h.card('calendar', {'action': 'create', 'start': 'secret words'}),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          isNot(contains('secret')),
        ),
      ),
    );
    await expectLater(h.card('nothing', const {}), throwsStateError);
  });
}
