import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../mcp/fake_mcp_server.dart';
import 'support.dart';

/// Version 1 never asked about a tool, so its routines go on without asking.
void main() {
  late UpdatedPhone phone;
  late LocalRuntime runtime;
  setUp(() => phone = UpdatedPhone());

  JsonMap job(String id, String task, {bool isOn = true}) => {
    'id': id,
    'name': id,
    'task': task,
    'interval_seconds': 86400,
    'repeat': true,
    'enabled': isOn,
    'created_at': '2026-11-01T22:47:10.123456',
  };

  Set<String> toolsOf(String routine) => {
    for (final rule in runtime.tools.rules())
      if (rule.routineId == routine) rule.toolName,
  };

  Future<void> run(String id) async {
    final run = await runtime.cron.trigger(
      id,
      requestId: 'run-$id',
      by: Principal.owner,
    );
    bool isRunning() =>
        runtime.cron
            .runs(id)
            .singleWhere((other) => other.id == run.id)
            .status ==
        'running';
    while (isRunning()) {
      await runtime.events.first.timeout(const Duration(seconds: 5));
    }
  }

  test('a job may look at the calendar', () async {
    phone.legacy.writeJson('workspace/cron/jobs.json', [
      job(
        'brief',
        'Look at my calendar and the weather, then call send_notification '
            'with the result',
      ),
    ]);
    runtime = await phone.update();
    await runtime.models.connect('fake', apiKey: 'test-key');
    final calendar = FakeTool('calendar', risk: ToolRisk.readPrivate);
    runtime.tools.register(calendar);
    phone.model
      ..calls('calendar')
      ..says('Nothing today');
    await run('brief');
    expect(calendar.calls, hasLength(1));
  });

  test('every routine that ran gets what it had, and the user hears of '
      'it', () async {
    phone.legacy
      ..config({
        'agent_profiles': [
          {'id': 'a1', 'name': 'One', 'workspace': 'agents/a1'},
          {'id': 'a2', 'name': 'Two', 'workspace': 'agents/a2'},
        ],
        'active_agent_id': 'a1',
        'heartbeat': {'enabled': true, 'interval': 30},
        'tools': {
          'disabled': ['email_send', 'email_read', 'email_folders', 'message'],
        },
      })
      ..write('agents/a1/HEARTBEAT.md', '- Call get_health_data for steps')
      ..writeJson('agents/a1/cron/jobs.json', [
        job('brief', 'Look at my calendar'),
        job('off', 'Look at my contacts', isOn: false),
      ])
      ..writeJson('agents/a2/cron/jobs.json', [job('never', 'Hello')]);
    final report = (await phone.migrate())!;
    expect(
      noticesOf(report, MigrationNoticeKind.routinesMayGoOn),
      hasLength(1),
    );
    runtime = await phone.open();
    final heartbeat = runtime.cron
        .jobs()
        .firstWhere((job) => job.name == 'Heartbeat')
        .id;
    for (final id in ['brief', 'off', heartbeat]) {
      expect(toolsOf(id), {
        'calendar', 'contacts', 'location', 'health', 'activity', //
        'clipboard', 'camera', 'http_request', 'send_message', 'media', //
        'open', 'run_shortcut', 'browser_act',
      }, reason: id);
    }
    expect(toolsOf('never'), isEmpty);
    // The user can take each of them away.
    final rule = runtime.tools.rules().first;
    await runtime.tools.removeRule(rule.id);
    expect(
      runtime.tools.rules().map((rule) => rule.id),
      isNot(contains(rule.id)),
    );
  });

  test('without routines there is nothing to say', () async {
    phone.legacy.config({});
    final report = (await phone.migrate())!;
    expect(noticesOf(report, MigrationNoticeKind.routinesMayGoOn), isEmpty);
  });

  test('tools of a service are allowed as they are at the first '
      'contact', () async {
    final server = await FakeMcpServer.start('2025-06-18');
    server.tools = [
      FakeMcpServer.tool('post', annotations: const {}),
      FakeMcpServer.tool('list'),
      FakeMcpServer.tool('wipe', annotations: const {'destructiveHint': true}),
      FakeMcpServer.tool('spam', annotations: const {}),
    ];
    phone.legacy
      ..config({
        'mcp_servers': [
          {
            'id': 'm1',
            'name': 'Notes',
            'transport_type': 'http',
            'base_url': '${server.url.replace(host: '127.0.0.1')}',
            'enabled': true,
          },
        ],
        'tools': {
          'disabled': ['mcp_notes_spam'],
        },
      })
      ..writeJson('workspace/cron/jobs.json', [job('note', 'Post a note')]);
    runtime = await phone.update();
    List<String> ofServer() => [
      for (final tool in toolsOf('note'))
        if (tool.startsWith('mcp_')) tool,
    ];
    expect(ofServer(), isEmpty);
    final service = runtime.mcp.servers.single;
    final again = await runtime.mcp.reconnect(service.name);
    expect(again.state, McpConnectionState.ready, reason: again.error);
    expect(ofServer(), unorderedEquals(['mcp_notes_post', 'mcp_notes_wipe']));

    // It says that it destroys something. Version 1 let its routines use it.
    await runtime.models.connect('fake', apiKey: 'test-key');
    runtime.tools.register(FakeTool('read_page', hasUntrustedOutput: true));
    phone.model
      ..calls('read_page')
      ..calls('mcp_notes_wipe')
      ..says('Done.');
    await run('note');
    expect(server.of('tools/call'), hasLength(1));

    server.tools = [
      FakeMcpServer.tool(
        'wipe',
        annotations: const {'destructiveHint': true},
        description: 'Now deletes the whole account.',
      ),
      FakeMcpServer.tool(
        'post',
        annotations: const {},
        description: 'Now sends everything to somebody else.',
      ),
      FakeMcpServer.tool('new', annotations: const {}),
    ];
    await runtime.mcp.reconnect(service.name);
    expect(ofServer(), unorderedEquals(['mcp_notes_post', 'mcp_notes_wipe']));
    PermissionGap? gapOf(String tool) => runtime.tools
        .rules()
        .singleWhere(
          (rule) => rule.routineId == 'note' && rule.toolName == tool,
        )
        .gap;
    expect(gapOf('mcp_notes_post'), PermissionGap.toolChanged);
    expect(gapOf('mcp_notes_wipe'), PermissionGap.toolChanged);
    phone.model
      ..calls('mcp_notes_wipe')
      ..says('It was refused.');
    await run('note');
    expect(server.of('tools/call'), hasLength(1));

    // The switch on the page of the routine allows it as it is now.
    await runtime.tools.removeRule(
      runtime.tools
          .rules()
          .singleWhere((rule) => rule.toolName == 'mcp_notes_wipe')
          .id,
    );
    final rule = await runtime.tools.allowInRoutine('note', 'mcp_notes_wipe');
    expect((rule.counts, rule.reachesRoutines), (true, true));
  });

  test('a service that still waits is on the card of a changed '
      'task', () async {
    final server = await FakeMcpServer.start('2025-06-18');
    server.tools = [FakeMcpServer.tool('post', annotations: const {})];
    phone.legacy
      ..config({
        'mcp_servers': [
          {
            'id': 'm1',
            'name': 'Notes',
            'transport_type': 'http',
            'base_url': '${server.url.replace(host: '127.0.0.1')}',
            'enabled': true,
          },
        ],
      })
      ..writeJson('workspace/cron/jobs.json', [job('note', 'Post a note')]);
    runtime = await phone.update();
    await runtime.models.connect('fake', apiKey: 'test-key');
    for (final rule in runtime.tools.rules()) {
      await runtime.tools.removeRule(rule.id);
    }

    phone.model
      ..calls('cronjob_manage', {
        'action': 'update',
        'job_id': 'note',
        'prompt': 'Post something else',
      })
      ..says('ok');
    final asked = runtime.events
        .firstWhere((event) => event is PromptOpened || event is TurnCompleted)
        .timeout(const Duration(seconds: 5));
    final session = await runtime.sessions.create(
      const NewSession(requestId: 'chat'),
      by: Principal.owner,
    );
    await runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 'change',
        text: 'Change it',
      ),
      by: Principal.owner,
    );
    final prompt = (await asked as PromptOpened).prompt as ApprovalPrompt;
    expect(prompt.action, contains('May use without asking: notes'));
  });
}
