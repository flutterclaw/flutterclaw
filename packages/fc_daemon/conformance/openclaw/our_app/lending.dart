// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';

import 'support.dart';

/// What to pass to the commands that need something.
final Map<String, JsonMap> _parameters = {
  'contacts.search': {'query': 'Ada'},
  'contacts.add': {'givenName': 'Grace', 'familyName': 'Example'},
  'calendar.add': {
    'title': 'Lunch',
    'startISO': '2027-01-05T12:00:00Z',
    'endISO': '2027-01-05T13:00:00Z',
  },
  'reminders.add': {'title': 'Milk'},
  'system.notify': {'title': 'Hello', 'body': 'From the gateway'},
  'camera.clip': {'durationMs': 500},
  'system.run': {
    'command': ['sh', '-c', 'echo from-the-phone'],
  },
  'system.run.prepare': {
    'command': ['sh', '-c', 'echo from-the-phone'],
  },
  'system.which': {
    'bins': ['sh'],
  },
  'notifications.actions': {'key': 'none', 'action': 'dismiss'},
};

/// Lends the phone as the settings do, and lets the gateway use it.
Future<void> checkLending(
  Report report,
  Installation app,
  Machine machine,
) async {
  final now = DateTime.now().toUtc();
  app.phone.calendars.add('Standup', now.add(const Duration(hours: 1)));
  app.phone.contacts.add('Ada', familyName: 'Example');
  final everything = LendingRules(
    abilities: {
      for (final ability in PhoneAbility.values)
        ability: const AbilityAccess(look: Access.on, change: Access.on),
    },
  );
  late List<String> commands;

  await report.part('lend: the gateway waits for its owner', () async {
    await app.store.book.lend(machine.id);
    await app.store.book.setRules(Borrower(machine.id, null), everything);
    await until('a warning', () => machine.info.value.warning != null);
    final warning = machine.info.value.warning!;
    check(warning.kind == TroubleKind.waitingForApproval, warning);
    final command = warning.suggestion!;
    final pending = await openclaw(['nodes', 'pending']);
    check(pending.contains(command.split(' ').last), pending);
    await openclaw(command.split(' ').skip(1).toList());
    await until('no warning', () => machine.info.value.warning == null);
    return command.replaceAll(RegExp('[0-9a-f-]{36}'), '<id>');
  });
  await report.part('lend: what the gateway may use', () async {
    final node = jsonIn(
      await openclaw(['nodes', 'describe', '--node', 'Our phone', '--json']),
    );
    commands = [...(node['commands']! as List).cast<String>()];
    check(commands.contains('camera.snap'), commands);
    return commands.join(' ');
  });
  for (final command in [...commands]) {
    await report.part('command $command', () async {
      if (command == 'system.run') {
        return 'only through the exec tool, see below';
      }
      final parameters = jsonEncode(_parameters[command] ?? const {});
      try {
        final answer = await openclaw([
          ...['nodes', 'invoke', '--node', 'Our phone', '--command', command],
          ...['--params', parameters, '--json'],
        ]);
        final text = answer.replaceAll(RegExp(r'\s+'), ' ');
        return text.length > 160 ? '${text.substring(0, 160)}...' : text;
      } on StateError catch (error) {
        // There is no such notification, and it says so.
        if (command == 'notifications.actions') return '$error'.split('\n')[0];
        rethrow;
      }
    });
  }

  final chat = machine.newChat('main')..isVisible = true;
  Future<String> agent(String call) async {
    final before = _repliesOf(chat).length;
    chat.send(ChatMessage(text: call));
    await until('an answer to $call', () => _repliesOf(chat).length > before);
    return _repliesOf(chat).last.text;
  }

  Future<String> nodes(JsonMap input, [String more = '']) =>
      agent('[[tool nodes ${jsonEncode(input)}]] $more');
  await report.part('agent: camera', () async {
    final text = await nodes({
      ...{'action': 'camera_snap', 'node': 'Our phone', 'facing': 'back'},
    });
    check(app.phone.calls.any((call) => '$call'.contains('snap')), text);
    return text.replaceAll('\n', ' ');
  });
  await report.part('agent: calendar', () async {
    final text = await nodes({
      ...{'action': 'invoke', 'node': 'Our phone'},
      ...{'invokeCommand': 'calendar.events', 'invokeParamsJson': '{}'},
    });
    check(text.contains('Standup'), text);
    return null;
  });
  await report.part('agent: a card on the phone', () async {
    await app.store.book.setRules(
      Borrower(machine.id, null),
      everything.withAccess(PhoneAbility.location, AbilityAccess.ask),
    );
    app.answer = LendingAnswer.refuse;
    final refused = await nodes({
      ...{'action': 'location_get', 'node': 'Our phone'},
    });
    check(app.cards.isNotEmpty && !refused.contains('52.52'), refused);
    app.answer = LendingAnswer.once;
    final given = await nodes({
      ...{'action': 'location_get', 'node': 'Our phone'},
    }, 'again');
    check(given.contains('52.52'), given);
    return refused.split('\n').where((line) => line.contains('action=')).join();
  });
  await report.part('agent: a command in the Linux of the phone', () async {
    final before = _repliesOf(chat).length;
    const run = {
      ...{'command': 'echo from-the-phone', 'host': 'node'},
      'node': 'Our phone',
    };
    chat.send(ChatMessage(text: '[[tool exec ${jsonEncode(run)}]]'));
    var asks = 0;
    await until('an answer', () async {
      if (machine.asks.value.firstOrNull case final ApprovalAsk ask) {
        asks++;
        await machine.decide(ask, ApprovalChoice.once);
      }
      return _repliesOf(chat).length > before;
    });
    final text = _repliesOf(chat).last.text;
    check(text.contains('from-the-phone'), text);
    return 'asked $asks time(s): ${text.replaceAll('\n', ' ')}';
  });
  await report.part('taken back', () async {
    await app.store.book.takeBack(machine.id);
    await until('the node is gone', () async {
      final status = jsonIn(await openclaw(['nodes', 'status', '--json']));
      return (status['nodes']! as List).cast<JsonMap>().every(
        (node) => node['connected'] != true,
      );
    });
    return null;
  });
  chat.close();
}

List<AgentReply> _repliesOf(ChatHandle chat) => [
  for (final item in chat.timeline.value.items)
    if (item is AgentReply && !item.isLive) item,
];
