import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:test/test.dart';

import 'support/lending_kit.dart';
import 'support/loans_kit.dart';
import 'support/node_bench.dart';

const Map<String, (PhoneAbility, JsonMap)> _operations = {
  'calendar.events': (
    PhoneAbility.calendar,
    {'start': '2027-01-05T00:00:00Z', 'end': '2027-01-06T00:00:00Z'},
  ),
  'calendar.create': (
    PhoneAbility.calendar,
    {
      'title': 'x',
      'start': '2027-01-05T00:00:00Z',
      'end': '2027-01-06T00:00:00Z',
    },
  ),
  'reminders.list': (PhoneAbility.reminders, {}),
  'reminders.create': (PhoneAbility.reminders, {'title': 'x'}),
  'reminders.update': (PhoneAbility.reminders, {'id': 'x', 'title': 'y'}),
  'reminders.complete': (PhoneAbility.reminders, {'id': 'x'}),
  'health.summary': (
    PhoneAbility.health,
    {'start': '2027-01-03T00:00:00Z', 'end': '2027-01-04T00:00:00Z'},
  ),
  'health.log': (
    PhoneAbility.health,
    {
      'entries': [
        {'metric': 'water', 'value': 1},
      ],
    },
  ),
  'location.current': (PhoneAbility.location, {}),
  'contacts.search': (PhoneAbility.contacts, {'query': 'x'}),
  'alarms.list': (PhoneAbility.alarms, {}),
  'alarms.create': (PhoneAbility.alarms, {'time': '07:00'}),
  'timers.start': (PhoneAbility.alarms, {'duration_seconds': 5}),
  'alarms.cancel': (PhoneAbility.alarms, {'id': 'x'}),
};

const Map<String, (PhoneAbility, JsonMap)> _commands = {
  'device.info': (PhoneAbility.status, {}),
  'device.status': (PhoneAbility.status, {}),
  'camera.snap': (PhoneAbility.camera, {}),
  'camera.clip': (PhoneAbility.camera, {}),
  'photos.latest': (PhoneAbility.photos, {}),
  'location.get': (PhoneAbility.location, {}),
  'motion.activity': (PhoneAbility.motion, {}),
  'motion.pedometer': (PhoneAbility.motion, {}),
  'contacts.search': (PhoneAbility.contacts, {}),
  'contacts.add': (PhoneAbility.contacts, {'givenName': 'x'}),
  'calendar.events': (PhoneAbility.calendar, {}),
  'calendar.add': (
    PhoneAbility.calendar,
    {
      'title': 'x',
      'startISO': '2027-01-05T00:00:00Z',
      'endISO': '2027-01-06T00:00:00Z',
    },
  ),
  'reminders.list': (PhoneAbility.reminders, {}),
  'reminders.add': (PhoneAbility.reminders, {'title': 'x'}),
  'system.notify': (PhoneAbility.notices, {'title': 'x'}),
};

/// Calls that neither read nor change what belongs to the user.
const Set<String> _harmless = {
  'calendars.list',
  'camera.sides',
  'request',
  'health.shared',
};

void main() {
  group('Hermes', () {
    for (final MapEntry(key: name, value: (ability, given))
        in _operations.entries) {
      test('$name without permission, and with a no', () async {
        final kit = await LoansKit.create(
          rules: everythingOn(access: Access.ask),
        );
        final hermes = await HermesBench.open(kit);
        final alarm = await kit.phone.clock.startTimer(
          const Duration(minutes: 1),
        );
        kit.store.rememberAlarm(alarm!.id, const Borrower('studio', 'default'));
        final reminder = kit.phone.reminders.add('Call the bank');
        kit.phone.calls.clear();
        final arguments = {
          ...given,
          if (given.containsKey('id'))
            'id': ability == PhoneAbility.alarms ? alarm.id : reminder.id,
        };
        kit.user.reflex = LendingAnswer.refuse;
        var answer = await hermes.ask(name, arguments);
        expect(answer['status'], 'unavailable');
        expect(answer['error'], contains('said no'));
        expect(kit.user.cards, hasLength(1));

        // Known to be refused by the system, so there is nothing to ask.
        kit.phone.setPermission(ability, PermissionState.denied);
        answer = await hermes.ask(name, arguments);
        expect(answer['status'], 'unavailable');
        expect(answer['error'], contains('settings of the phone'));
        expect(kit.user.cards, hasLength(1));

        // The user says yes to us and no to the system.
        kit.phone
          ..setPermission(ability, PermissionState.notAsked)
          ..userAnswers[ability] = PermissionState.denied;
        kit.user.reflex = LendingAnswer.once;
        answer = await hermes.ask(name, arguments);
        expect(answer['status'], 'unavailable');
        expect(
          kit.phone.called.toSet().difference(_harmless),
          // The card needs the title of the reminder it is about.
          name == 'reminders.update' || name == 'reminders.complete'
              ? {'reminders.read'}
              : name == 'alarms.cancel'
              ? {'clock.alarms'}
              : isEmpty,
        );
      });
    }
  });

  group('OpenClaw', () {
    for (final MapEntry(key: name, value: (ability, params))
        in _commands.entries) {
      test('$name without permission, and with a no', () async {
        final kit = await LoansKit.create(
          rules: everythingOn(access: Access.ask),
        );
        final node = await NodeBench.open(kit);
        kit.user.reflex = LendingAnswer.refuse;
        expect(await node.code(name, params), 'UNAVAILABLE');
        kit.phone.setPermission(ability, PermissionState.denied);
        final denied = await node.error(name, params);
        expect(
          denied['code'],
          anyOf(
            endsWith('_PERMISSION_REQUIRED'),
            'NOT_AUTHORIZED',
            'UNAVAILABLE',
          ),
        );
        expect(denied['message'], isNot(contains(denied['code'])));
        expect(kit.user.cards, hasLength(1));
        kit.phone
          ..setPermission(ability, PermissionState.notAsked)
          ..userAnswers[ability] = PermissionState.denied;
        kit.user.reflex = LendingAnswer.once;
        await node.error(name, params);
        expect(kit.phone.called.toSet().difference(_harmless), isEmpty);
      });
    }
  });

  test('a slow user is asked once although the lease ends', () async {
    final kit = await LoansKit.create(rules: everythingOn(access: Access.ask));
    final hermes = await HermesBench.open(kit);
    for (var i = 0; i < 3; i++) {
      hermes.send('contacts.search', {'query': 'Ann'}, 'slow');
      await settle();
    }
    expect(kit.user.cards, hasLength(1));
    kit.user.card.answer(LendingAnswer.once);
    await settle();
    final answer = hermes.plugin.results['slow']!;
    expect(answer.first.object('result')!['status'], 'succeeded');
    expect(answer.first['lease'], isNot('lease-slow-0'));
    expect(
      kit.phone.called.where((name) => name == 'contacts.search'),
      hasLength(1),
    );
  });

  test('a change that was begun before a crash is not repeated', () async {
    final kit = await LoansKit.create(rules: everythingOn());
    final hermes = await HermesBench.open(kit);
    final held = kit.phone.hold('clock.startTimer');
    hermes.send('timers.start', {'duration_seconds': 5}, 'cut');
    await settle();
    final again = await HermesBench.open(kit);
    final answer = await again.ask('timers.start', {
      'duration_seconds': 5,
    }, 'cut');
    expect(answer['status'], 'failed');
    expect(answer['error'], contains('may or may not'));
    held.complete();
    await settle();
    expect(kit.phone.clock.all, hasLength(1));
  });
}
