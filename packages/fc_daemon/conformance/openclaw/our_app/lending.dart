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
};

/// Media has actions of its own in the tool of the gateway.
const Map<String, JsonMap> _actions = {
  'camera.list': {'action': 'camera_list'},
  'camera.snap': {'action': 'camera_snap', 'facing': 'back'},
  'camera.clip': {'action': 'camera_clip', 'durationMs': 500},
  'photos.latest': {'action': 'photos_latest', 'limit': 1},
};

extension on String {
  String cut(int length) => this.length > length ? substring(0, length) : this;
}

final LendingRules everything = LendingRules(
  abilities: {
    for (final ability in PhoneAbility.values)
      ability: const AbilityAccess(look: Access.on, change: Access.on),
  },
);

/// Lends the phone as the settings do, and lets the gateway use it.
Future<void> checkLending(
  Report report,
  Installation app,
  Machine machine,
) async {
  final now = DateTime.now().toUtc();
  app.phone.calendars.add('Standup', now.add(const Duration(hours: 1)));
  app.phone.contacts.add('Ada', familyName: 'Example');
  final notice = app.phone.notifications.add('Mail', title: 'Hi');
  final parameters = {
    ..._parameters,
    'notifications.actions': {'key': notice.key, 'action': 'dismiss'},
  };
  late List<String> commands;

  await report.part('lend: the gateway waits for its owner', () async {
    final commands = await _letIn(app, machine, 'Our phone', everything);
    return commands.join(', ').replaceAll(RegExp('[0-9a-f-]{36}'), '<id>');
  });
  await report.part('lend: what the gateway may use', () async {
    final node = jsonIn(
      await openclaw([
        'nodes',
        'describe',
        '--node',
        'Our phone (FlutterClaw)',
        '--json',
      ]),
    );
    commands = [...(node['commands']! as List).cast<String>()];
    check(commands.contains('camera.snap'), commands);
    return commands.join(' ');
  });
  final chat = machine.newChat('main')..isVisible = true;
  Future<String> agent(String call) async {
    final before = _repliesOf(chat).length;
    chat.send(ChatMessage(text: call));
    await until('an answer to $call', () => _repliesOf(chat).length > before);
    return _repliesOf(chat).last.text;
  }

  Future<String> nodes(JsonMap input, [String more = '']) =>
      agent('[[tool nodes ${jsonEncode(input)}]] $more');
  for (final command in commands) {
    // Preparing and running a command is up to the exec tool, see below.
    if (command.startsWith('system.run')) continue;
    await report.part('agent: $command', () async {
      final own = _actions[command];
      final text = await nodes({
        'node': 'Our phone (FlutterClaw)',
        ...?own,
        if (own == null) ...{
          ...{'action': 'invoke', 'invokeCommand': command},
          'invokeParamsJson': jsonEncode(parameters[command] ?? const {}),
        },
      }, command);
      final shown = text.replaceAll(RegExp(r'\s+'), ' ');
      check(
        !text.contains('agent=main node=') && !text.contains('omitted'),
        shown,
      );
      check(command != 'system.which' || shown.contains('/sh'), shown);
      final start = shown.indexOf('{');
      return shown.substring(start < 0 ? 0 : start).cut(200);
    });
  }
  await report.part('what the phone did', () {
    final calls = '${app.phone.calls}';
    for (final name in ['camera.snap', 'calendars.events', 'contacts']) {
      check(calls.contains(name), '$name is not in $calls');
    }
    check(app.phone.notifications.posted.isEmpty, 'It is still there');
    return null;
  });
  await report.part('agent: a card on the phone', () async {
    await app.store.book.setRules(
      Borrower(machine.id, null),
      everything.withAccess(PhoneAbility.location, AbilityAccess.ask),
    );
    app.answer = LendingAnswer.refuse;
    final refused = await nodes({
      ...{'action': 'location_get', 'node': 'Our phone (FlutterClaw)'},
    });
    check(app.cards.isNotEmpty && !refused.contains('52.52'), refused);
    app.answer = LendingAnswer.once;
    final given = await nodes({
      ...{'action': 'location_get', 'node': 'Our phone (FlutterClaw)'},
    }, 'again');
    check(given.contains('52.52'), given);
    return refused.split('\n').where((line) => line.contains('action=')).join();
  });
  await report.part('agent: a command in the Linux of the phone', () async {
    final before = _repliesOf(chat).length;
    const run = {
      ...{'command': 'echo from-the-phone', 'host': 'node'},
      'node': 'Our phone (FlutterClaw)',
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

/// Reminders exist on iPhones only. The agent is asked from [owner]: the code of
/// a gateway without encryption gives too few rights for the tool `nodes`.
Future<void> checkIPhoneLending(
  Report report,
  Installation app,
  Machine machine, {
  required Machine owner,
}) async {
  await report.part('an iPad lends: reminders', () async {
    await _letIn(app, machine, 'Our iPad', everything);
    final chat = owner.newChat('main')..isVisible = true;
    for (final (command, input) in [
      ('reminders.add', _parameters['reminders.add']!),
      ('reminders.list', const <String, Object?>{}),
    ]) {
      final before = _repliesOf(chat).length;
      final call = {
        ...{'action': 'invoke', 'node': 'Our iPad (FlutterClaw)'},
        'invokeCommand': command,
        'invokeParamsJson': jsonEncode(input),
      };
      chat.send(
        ChatMessage(text: '[[tool nodes ${jsonEncode(call)}]] $command'),
      );
      await until(command, () => _repliesOf(chat).length > before);
      final text = _repliesOf(chat).last.text;
      check(text.contains('Milk') && !text.contains('agent=main node='), text);
    }
    chat.close();
    await app.store.book.takeBack(machine.id);
    return null;
  });
}

/// Lends with [rules] and runs what the app says until the gateway has
/// accepted everything. Returns these commands.
Future<List<String>> _letIn(
  Installation app,
  Machine machine,
  String name,
  LendingRules rules,
) async {
  await app.store.book.lend(machine.id);
  await app.store.book.setRules(Borrower(machine.id, null), rules);
  // First the phone as a node, then what it offers. The app shows both.
  final commands = <String>[];
  while (!await _isAccepted(name)) {
    String? next() => machine.info.value.warning?.suggestion;
    await until(
      'another command',
      () =>
          (next() ?? '').contains(' approve ') && next() != commands.lastOrNull,
      shown: () => '$commands ${machine.info.value.warning}',
    );
    final warning = machine.info.value.warning!;
    check(warning.kind == TroubleKind.waitingForApproval, warning);
    final command = warning.suggestion!;
    commands.add(command);
    final [_, group, _, id] = command.split(' ');
    final waiting = await openclaw([
      group,
      group == 'nodes' ? 'pending' : 'list',
    ]);
    check(waiting.contains(id), waiting);
    await openclaw(command.split(' ').skip(1).toList());
    await until('its effect', () => next() != command);
  }
  await until('no warning', () => machine.info.value.warning == null);
  return commands;
}

/// Whether the gateway has accepted what the phone offers. One that came with a
/// setup code is accepted before it offers anything.
Future<bool> _isAccepted(String name) async {
  final status = jsonIn(await openclaw(['nodes', 'status', '--json']));
  final node = (status['nodes']! as List)
      .cast<JsonMap>()
      .where((node) => '${node['displayName']}'.startsWith(name))
      .firstOrNull;
  return node?.str('approvalState') == 'approved' &&
      (node!['commands'] as List? ?? const []).isNotEmpty;
}

List<AgentReply> _repliesOf(ChatHandle chat) => [
  for (final item in chat.timeline.value.items)
    if (item is AgentReply && !item.isLive) item,
];
