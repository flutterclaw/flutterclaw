import 'package:fc_core/fc_core.dart';
import 'package:fc_core/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/consent/problem_words.dart';
import 'package:fc_phone/src/lending/lending_failure.dart';
import 'package:test/test.dart';

import 'support/loans_kit.dart';
import 'support/node_bench.dart';

/// Every line of a card about lending is a phrase, or it is what the agent has
/// written or what is on the phone. The agent of this test writes Greek.
void main() {
  // On the phone.
  const known = ['Personal', 'Reminders', 'Chat'];

  Future<LoansKit> open({required bool isAndroid}) async {
    final kit = await LoansKit.create(
      isAndroid: isAndroid,
      rules: everythingOn(access: Access.ask),
      phrases: markedPhrases,
      prepare: (phone) {
        phone.notifications.add('Chat', title: 'Ωμέγα', canReply: true);
        if (!isAndroid) phone.reminders.add('Ωμέγα');
      },
    );
    kit.user.reflex = LendingAnswer.once;
    return kit;
  }

  Future<void> check(LoansKit kit) async {
    expect(kit.user.cards, isNotEmpty);
    final shown = [
      for (final card in kit.user.cards) ?card.request.detail,
      for (final entry in await kit.history) ...[
        ?entry.request.detail,
        ?entry.problem,
      ],
    ];
    for (final text in shown) {
      expect(unmarked(text, values: known), isEmpty, reason: text);
    }
  }

  test('for the agents of Hermes', () async {
    const period = {
      'start': '2027-01-03T00:00:00Z',
      'end': '2027-01-04T00:00:00Z',
    };
    final kit = await open(isAndroid: false);
    final hermes = await HermesBench.open(kit);
    final id = kit.phone.reminders.items.single.id;
    for (final (operation, arguments) in <(String, JsonMap)>[
      ('calendar.events', period),
      ('calendar.create', {'title': 'Ωμέγα', 'notes': 'Ω\n' * 2000, ...period}),
      ('reminders.list', {}),
      (
        'reminders.create',
        {'title': 'Ωμέγα', 'priority': 'high', 'notes': 'Ω'},
      ),
      (
        'reminders.update',
        {'id': id, 'clear_due': true, 'priority': 'none', 'notes': ''},
      ),
      ('reminders.complete', {'id': id}),
      ('health.summary', period),
      (
        'health.log',
        {
          'food': 'Ωμέγα',
          'entries': [
            {'metric': 'water', 'value': 1.5},
          ],
        },
      ),
      ('location.current', {}),
      ('contacts.search', {'query': 'Ωμέγα'}),
      ('alarms.list', {}),
      ('alarms.create', {'time': '07:00', 'label': 'Ωμέγα'}),
      (
        'alarms.create',
        {
          'time': '07:00',
          'weekdays': ['monday', 'sunday'],
        },
      ),
      ('timers.start', {'duration_seconds': 3661}),
    ]) {
      await hermes.ask(operation, arguments);
    }
    final timer = await hermes.data('timers.start', {'duration_seconds': 60});
    await hermes.data('alarms.cancel', {'id': timer['id']});
    await check(kit);
  });

  for (final isAndroid in [true, false]) {
    test('for OpenClaw on ${isAndroid ? 'Android' : 'iOS'}', () async {
      final kit = await open(isAndroid: isAndroid);
      final node = await NodeBench.open(kit);
      final key = kit.phone.notifications.posted.single.key;
      final sent = [
        for (final (command, params) in <(String, JsonMap)>[
          ('device.info', {}),
          ('camera.snap', {'facing': 'front'}),
          ('camera.clip', {'durationMs': 1500, 'includeAudio': false}),
          ('camera.clip', {}),
          ('photos.latest', {'limit': 1}),
          ('photos.latest', {'limit': 9}),
          ('location.get', {}),
          ('motion.pedometer', {}),
          ('contacts.search', {'query': 'Ωμέγα'}),
          ('contacts.add', {'givenName': 'Ωμέγα'}),
          (
            'calendar.add',
            {
              'title': 'Ωμέγα',
              'startISO': '2027-01-05T00:00:00Z',
              'endISO': '2027-01-06T00:00:00Z',
            },
          ),
          ('reminders.add', {'title': 'Ωμέγα'}),
          ('system.notify', {'title': 'Ωμέγα', 'body': 'Ω'}),
          (
            'notifications.actions',
            {'key': key, 'action': 'reply', 'replyText': 'Ω'},
          ),
        ])
          node.send(command, params),
      ];
      await until(() => sent.every(node.results.containsKey));
      await check(kit);
    });
  }

  test('and so is what went wrong', () {
    for (final error in <Object>[
      for (final obstacle in Obstacle.values)
        PhoneUnavailable(obstacle, 'For the agent'),
      const PhoneFailed('For the agent'),
      const LendingFailure('For the agent'),
      StateError('private'),
    ]) {
      expect(unmarked(problemInWords(markedPhrases(), error)), isEmpty);
    }
  });
}
