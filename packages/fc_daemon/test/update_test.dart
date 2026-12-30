import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// The data of a phone with version 2.0.0, which that version has written: two
/// agents, chats, routines, rules, messengers, clients and a service. The app was
/// ended while two agents were at work, one of them in the middle of sending.
/// `outside.json` is what the keychain held.
void main() {
  late Directory folder;
  late FakeHost host;
  late ScriptedModel model;
  late FakeChannel telegram;
  late FakeChannel slack;
  late ShiftedClock clock;
  late Map<String, Object?> outside;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('fc_update_');
    final unpacked = Process.runSync('tar', [
      '-xzf',
      'test/fixtures/home-2.0.0.tar.gz',
      '-C',
      folder.path,
    ]);
    expect(unpacked.exitCode, 0, reason: '${unpacked.stderr}');
    outside = jsonDecode(
      File('${folder.path}/outside.json').readAsStringSync(),
    ) as Map<String, Object?>;
    host = FakeHost(tools: [_mail]);
    for (final MapEntry(:key, :value)
        in (outside['secrets']! as Map<String, Object?>).entries) {
      host.secrets.values[key] = value! as String;
    }
    clock = ShiftedClock()
      ..offset = DateTime.utc(2026, 12, 29, 18, 25).difference(DateTime.now());
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<LocalNode> start() async {
    model = ScriptedModel();
    telegram = FakeChannel();
    slack = FakeChannel(
      id: 'slack',
      name: 'Slack',
      account: const ChannelAccount(id: 'B1', name: 'Claw'),
      fields: const [
        ChannelField(key: 'bot_token', label: 'Bot token', isSecret: true),
        ChannelField(key: 'app_token', label: 'App token', isSecret: true),
      ],
    );
    final node = await LocalNode.start(
      NodeOptions(home: folder.path, version: '2.1.0'),
      host: host,
      // No test opens ports that another one could have.
      configure: {
        'gateway': {'enabled': false},
      },
      clock: clock,
      llm: ({required providers, required credentials, required environment}) =>
          model,
      whatsApp: null,
      channelKinds: [telegram, slack],
    );
    addTearDown(node.close);
    await telegram.connected;
    await slack.connected;
    return node;
  }

  /// Everything people see of all chats.
  List<String> chatsOf(LocalNode node) => [
    for (final chat
        in node.runtime.sessions.list(const SessionQuery(limit: 100)).sessions)
      for (final message
          in node.runtime.sessions
              .messages(chat.id, const MessageQuery(limit: 100))
              .messages)
        '${chat.title}: ${message.role}: ${message.text}',
  ]..sort();

  bool isIdle(LocalNode node) =>
      node.runtime.sessions.active.every((chat) => chat.title == 'Unfinished');

  test('nothing of 2.0.0 is lost', () async {
    final node = await start();
    final runtime = node.runtime;

    expect(runtime.agents.all.map((agent) => agent.name), [
      'FlutterClaw',
      'Nora',
    ]);
    expect(
      await runtime.agents.readDocument('nora', AgentDocument.soul), //
      'You love plants.',
    );
    expect(runtime.memory.entries('default', AgentDocument.memory), [
      'The cat is called Milo.',
    ]);
    expect(runtime.memory.entries('default', AgentDocument.user), [
      'Is called Ana.',
    ]);
    expect(runtime.memory.entries('nora', AgentDocument.memory), [
      'The roses are red.',
    ]);
    final skills = {
      for (final skill in runtime.skills.installed('default'))
        skill.name: skill.isEnabled,
    };
    expect(skills, containsPair('watering', true));
    expect(skills, containsPair('off-skill', false));

    expect(
      chatsOf(node),
      containsAll([
        'Notes: user: Write a list',
        'Notes: assistant: I may not.',
        'Garden: assistant: Water them.',
        'Unfinished: assistant: I am sending it.',
      ]),
    );
    final picture = runtime.sessions
        .list(const SessionQuery(limit: 100))
        .sessions
        .where((chat) => chat.title == 'Notes')
        .expand(
          (chat) => runtime.sessions
              .messages(chat.id, const MessageQuery(limit: 100))
              .messages,
        )
        .expand((message) => message.media)
        .single;
    expect(picture.mimeType, 'image/png');

    expect(runtime.models.defaultModel, const ModelRef('fake', 'best'));
    expect(
      {
        for (final provider in runtime.models.providers)
          if (provider.isConfigured) provider.id: provider.keys.length,
      },
      {'fake': 2, 'other': 1},
    );
    expect(
      runtime.tools.rules().map(
        (rule) => (rule.toolName, rule.scope, rule.routineId != null),
      ),
      unorderedEquals([
        ('mail', 'mail: send', false),
        ('mail', '', true),
        // The page of the routine that names the toolset "web" shows these now.
        for (final tool in ['web_extract', 'web_download', 'http_request'])
          (tool, '', true),
      ]),
    );
    expect(runtime.mcp.servers.single.hasCredential, isTrue);

    final clients = node.gateway.context.clients;
    expect(clients.clients.map((client) => client.label).toSet(), {
      'OpenClaw',
      'Hermes Desktop',
      'Hermes TUI',
      'Script',
    });
    expect(clients.renewLogin(outside['refresh']! as String), isNotNull);

    await telegram.receive('Are you there?', id: 'new');
    await _until(() => telegram.sent.isNotEmpty);
    expect(telegram.sent.last.text, 'ok');
  });

  test('settings stay, and what is new is on', () async {
    final runtime = (await start()).runtime;
    expect(runtime.config.value('agent.max_turns'), 40);
    expect(runtime.config.value('energy.mode'), 'open');
    expect(runtime.config.value('channels.slack.show_progress'), isFalse);
    expect(runtime.config.value('approvals.tools'), {
      'web_search': 'allow',
      'web_extract': 'ask',
      'write_file': 'deny',
    });

    expect(runtime.config.value('gateway.peer_api'), isTrue);
    expect(runtime.config.value('energy.reliability'), 'auto');
    expect(runtime.config.value('delegation.max_depth'), 3);
    for (final agent in runtime.agents.all) {
      expect(agent.isNew, isFalse, reason: 'it has met its user');
      expect(agent.fallbacks, isNull, reason: 'nobody has decided');
    }
  });

  test('routines go on, those of an agent with all their tools', () async {
    final cron = (await start()).runtime.cron;
    final jobs = {for (final job in cron.jobs()) job.name: job};
    expect(jobs.keys, {
      'Daily',
      'Every two hours',
      'By hand',
      'Once in 2030',
      'Paused',
      'Restricted by a client',
      'With tools',
    });
    expect(jobs['Daily']!.nextRunAt, DateTime.utc(2026, 12, 30, 8));
    expect(jobs['Daily']!.deliver?.channel, 'telegram');
    expect(jobs['Every two hours']!.repeatLimit, 5);
    expect(jobs['Paused']!.state, CronJobState.paused);
    expect(jobs['Restricted by a client']!.toolsets, ['files']);
    // The agent had named "web", and lost everything else with it.
    expect(jobs['With tools']!.toolsets, containsAll(['web', 'all']));
    expect(cron.runs(jobs['By hand']!.id), hasLength(1));
  });

  test('what was interrupted is not done twice', () async {
    var node = await start();
    await _until(() => isIdle(node));
    // The mail may have been sent, so its owner decides.
    expect(host.tools.calls, isEmpty);
    final unfinished = outside['unfinished']! as String;
    AdmissionStatus? state() => node.runtime.prompts.find(unfinished)?.status;
    expect(state(), AdmissionStatus.unknown);
    final chats = chatsOf(node);
    // The story had not begun, and the question had waited.
    expect(chats, contains('Waiting: assistant: ok'));
    expect(chats, contains('Unfinished: assistant: ok'));
    await node.close();

    node = await start();
    await _until(() => isIdle(node));
    expect(chatsOf(node), chats);
    expect(model.requests, isEmpty);
    expect(host.tools.calls, isEmpty);
    expect([...telegram.sent, ...slack.sent], isEmpty);
    expect(state(), AdmissionStatus.unknown);
  });

  test('a routine that was missed during the update runs once', () async {
    clock.offset += const Duration(hours: 3);
    var node = await start();
    List<CronRun> runs() => node.runtime.cron.runs(
      node.runtime.cron
          .jobs()
          .firstWhere((job) => job.name == 'Every two hours')
          .id,
    );
    await _until(() => runs().any((run) => run.endedAt != null));
    expect(runs(), hasLength(1));
    await node.close();

    node = await start();
    await _until(() => isIdle(node));
    expect(runs(), hasLength(1));
  });
}

const HostTool _mail = HostTool(
  descriptor: ToolDescriptor(
    name: 'mail',
    description: 'Mail.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    toolset: 'device',
    risk: ToolRisk.outbound,
  ),
);

Future<void> _until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      throw StateError('The condition did not come true');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}
