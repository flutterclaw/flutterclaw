import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'realistic_home.dart';
import 'support.dart';

void main() {
  late UpdatedPhone phone;
  late MigrationReport report;
  late LocalRuntime runtime;

  setUp(() async {
    phone = UpdatedPhone();
    writeRealisticHome(phone.legacy);
    report = (await phone.migrate())!;
    runtime = await phone.open();
  });

  test('the agents, their models and documents', () async {
    final agents = runtime.agents.all;
    expect(agents.map((agent) => agent.id), [
      'default',
      'chef-nono',
      'chef-nono-2',
    ]);
    expect(agents.map((agent) => agent.name), [
      'Luna',
      'Chef Ñoño',
      'Chef Ñoño',
    ]);
    expect(agents.first.emoji, '🌙');
    expect(agents[1].maxTurns, 24);
    // The first has the one for everybody, and nobody knows that of the third.
    expect(agents.map((agent) => agent.model), [
      null,
      const ModelRef('gemini', 'gemini-3.8-flash'),
      null,
    ]);
    expect(noticesOf(report, MigrationNoticeKind.modelUnknown).single.values, {
      'agent': 'chef-nono-2',
    });
    final soul = await runtime.agents.readDocument(
      'default',
      AgentDocument.soul,
    );
    expect(soul, contains('I am Luna and I am calm.'));
    expect(soul, contains('Born on a boat.'));
    expect(soul, isNot(contains('GLM')));
    expect(
      await runtime.agents.readDocument('default', AgentDocument.instructions),
      contains('The printer is called Bob.'),
    );
    expect(
      await runtime.agents.readDocument('chef-nono-2', AgentDocument.soul),
      isEmpty,
    );
  });

  test('memory in entries, and what does not fit', () async {
    expect(runtime.memory.entries('default', AgentDocument.user), [
      'Name: Sam',
      'Food: No nuts',
      'Food: Likes soup\n  - tomato most of all',
    ]);
    final kept = runtime.memory.entries('default', AgentDocument.memory);
    expect(kept.first, startsWith('Fact number 0 '));
    final over = noticesOf(report, MigrationNoticeKind.memoryOverLimit).single;
    expect(over.values['count'], 60 - kept.length);
    final daily = '${phone.home}/agents/default/memories/daily';
    expect(phone.newFiles, contains('$daily/${over.values['file']}'));
    expect(phone.newFiles, contains('Fact number 59 '));
    expect(phone.newFiles, contains('$daily/2026-12-01.md'));
    // Adding an entry works, so the limit is kept.
    expect(kept.join('\n§\n').length, lessThanOrEqualTo(2200));
  });

  test('files and skills', () async {
    final files = await runtime.files.list('default', '');
    expect(
      files.map((file) => file.name),
      unorderedEquals([
        'AGENTS.md',
        'HEARTBEAT.md',
        'automation',
        'notes',
        'skills',
      ]),
    );
    // Its own files next to the records of version 1.
    expect(
      (await runtime.files.list('default', 'automation')).single.name,
      'ideas.txt',
    );
    expect(
      (await runtime.files.list('default', 'skills')).single.name,
      'wishes.txt',
    );
    expect(
      utf8.decode(await runtime.files.read('default', 'notes/list.txt')),
      'eggs',
    );
    final tea = runtime.skills
        .installed('default')
        .singleWhere((skill) => skill.name == 'tea');
    expect(tea.description, 'Make tea');
    expect(
      await runtime.skills.read('default', 'tea', file: 'data/kinds.txt'),
      'green',
    );
    expect(report.counts.skills, 2);
    expect(
      runtime.skills.installed('default').map((skill) => skill.name),
      contains('broken'),
    );
  });

  test('the providers and their accounts', () async {
    expect(runtime.config.value('providers'), {
      'openrouter': {'enabled': true},
      'openai': {'enabled': true},
      // Its key was not in the keychain, but an agent uses it.
      'gemini': {'enabled': true},
      'bedrock': {
        'enabled': true,
        'base_url': 'https://bedrock-runtime.eu-west-1.amazonaws.com',
        'region': 'eu-west-1',
      },
      '192-168-1-20': {
        'enabled': true,
        'name': '192.168.1.20',
        'base_url': 'http://192.168.1.20:8080/v1',
        'wire': 'openai_chat',
      },
    });
    final own = runtime.models.providers.singleWhere(
      (view) => view.id == '192-168-1-20',
    );
    expect(own.isConfigured, isTrue);
    expect(own.accountLabel, 'sk-…0004');
    expect(
      runtime.models.defaultModel,
      const ModelRef('openrouter', 'z-ai/glm-5.3'),
    );
    JsonMap stored(String id) =>
        tryDecodeJsonObject(phone.host.secrets.values['provider.$id'])!;
    expect(
      stored('openrouter').objects('credentials').map((it) => it['secret']),
      [realisticSecrets[0], realisticSecrets[1], realisticSecrets[6]],
    );
    expect(stored('bedrock').objects('credentials').single, {
      'id': isA<String>(),
      'host': 'bedrock-runtime.eu-west-1.amazonaws.com',
      'kind': 'awsKeys',
      'secret': '${realisticSecrets[3]}:${realisticSecrets[4]}',
    });
    expect(
      stored('192-168-1-20').objects('credentials').single['host'],
      '192.168.1.20:8080',
    );
    expect(noticesOf(report, MigrationNoticeKind.secretMissing).single.values, {
      'kind': 'provider',
      'name': 'gemini',
    });
  });

  test('the chats, with their agents and parents', () {
    final all = sessionsOf(runtime);
    SessionRecord chat(String preview) =>
        all.singleWhere((session) => session.preview == preview);
    final garden = chat('With roses?');
    expect(garden.title, 'Garden plan');
    expect(garden.model, const ModelRef('192-168-1-20', 'qwen3'));
    expect(garden.agentId, 'default');
    expect(chat('A soup').agentId, 'chef-nono');
    expect(chat('Found').parentId, garden.id);
    expect(chat('Good morning').source, SessionSource.cron);
    expect(chat('From Telegram').key, 'agent:default:telegram:direct:100');
    expect(chat('In a Slack channel').key, 'agent:default:slack:group:C1');
    expect(report.counts.chats, 7);
    expect(report.counts.messages, 10);
  });

  test('the routines, none of which runs twice', () async {
    final jobs = {for (final job in runtime.cron.jobs()) job.id: job};
    expect(
      {
        for (final job in jobs.values)
          if (job.state == CronJobState.active) job.id: job.nextRunAt,
      },
      {
        // Monday, 9 o'clock in UTC, is the moment of the update.
        'job-1': DateTime.utc(2027, 1, 5, 8),
        'job-2': isA<DateTime>().having(
          (at) => at.difference(updateTime).inSeconds,
          'wait',
          inInclusiveRange(1, 120),
        ),
        'job-3': DateTime.utc(2027, 1, 10, 9),
        'default-heartbeat': updateTime.add(const Duration(minutes: 45)),
      },
    );
    expect((jobs['job-2']!.schedule as RunEvery).interval.inMinutes, 2);
    expect(
      {
        for (final notice in noticesOf(
          report,
          MigrationNoticeKind.routinePaused,
        ))
          notice.values['job']: notice.values['reason'],
      },
      {
        'job-4': 'missed',
        'job-5': 'dayAndWeekday',
        'job-6': 'schedule',
        'job-8': 'dormant',
      },
    );
    // It said Monday to Friday and ran every day.
    expect(
      noticesOf(report, MigrationNoticeKind.routineOnItsDays).single.values,
      {'job': 'job-1', 'agent': 'default'},
    );
    expect(jobs['job-7']!.state, CronJobState.paused);
    expect(jobs['job-1']!.runCount, 12);
    expect(jobs['job-1']!.lastSessionId, isNotNull);
    final heartbeat = jobs['default-heartbeat']!;
    expect(heartbeat.prompt, contains('HEARTBEAT.md'));
    expect(heartbeat.state, CronJobState.active);
    expect(heartbeat.nextRunAt!.isAfter(updateTime), isTrue);
    expect(
      noticesOf(report, MigrationNoticeKind.heartbeatIsRoutine).single.values,
      {'job': 'default-heartbeat', 'agent': 'default', 'isOn': true},
    );
    expect(
      utf8.decode(await runtime.files.read('default', 'HEARTBEAT.md')),
      contains('- Check the washing machine'),
    );
    expect((heartbeat.schedule as RunEvery).interval.inMinutes, 45);
    expect(runtime.cron.runs('job-1'), isEmpty);
    expect(phone.model.requests, isEmpty);
  });

  test('who could write still can, and nobody else', () {
    final channels = asJsonMap(runtime.config.value('channels'))!;
    expect(channels.object('telegram'), {
      'enabled': true,
      'dm_policy': 'ask',
      'allow_from': ['100', '200', '300'],
      'groups': {
        '-500': {'enabled': true, 'require_mention': false},
      },
    });
    // There the user had chosen that everybody can write.
    expect(channels.object('discord'), {'enabled': true, 'dm_policy': 'open'});
    expect(channels.object('slack'), {
      'enabled': true,
      'dm_policy': 'ask',
      'groups': {
        'C1': {'enabled': true, 'require_mention': false},
      },
    });
    expect(channels.object('signal'), {
      'enabled': false,
      'dm_policy': 'allowlist',
      'allow_from': ['+15550101'],
      'url': 'http://192.168.1.5:8080',
      'number': '+15550100',
    });
    // With the own number nobody else is told anything.
    expect(channels.object('whatsapp'), {
      'enabled': true,
      'account': '34600000000',
      'mode': 'self',
      'dm_policy': 'allowlist',
      'owners': ['self', '34600000000@s.whatsapp.net'],
    });
    final secrets = phone.host.secrets.values;
    expect(secrets['channel_telegram_token'], '123456:telegram-bot-token-0006');
    expect(secrets['channel_discord_token'], 'discord-bot-token-0007');
    expect(secrets['channel_slack_bot_token'], 'xoxb-slack-bot-token-0008');
    expect(secrets['channel_slack_app_token'], 'xapp-slack-app-token-0009');
    List<Object?> named(MigrationNoticeKind kind) => [
      for (final notice in noticesOf(report, kind)) notice.values['channel'],
    ];
    expect(named(MigrationNoticeKind.channelNowAsks), ['slack']);
    expect(named(MigrationNoticeKind.channelStaysOpen), ['discord']);
    expect(named(MigrationNoticeKind.channelNowListed), ['whatsapp']);
    expect(named(MigrationNoticeKind.channelGroupsGoOn), ['telegram', 'slack']);
    expect(named(MigrationNoticeKind.channelUnsupported), isEmpty);
    expect(runtime.config.value('gateway.lan'), isTrue);
    expect(runtime.config.value('gateway.peer_api'), isTrue);
    expect(runtime.config.value('gateway.openclaw_port'), 18800);
    // It started by itself, so its agents are to be reached all the time.
    expect(runtime.config.value('energy.mode'), 'always');
    expect(noticesOf(report, MigrationNoticeKind.gatewayStaysOpen), isNotEmpty);
    expect(runtime.config.value('approvals.tools'), {
      'terminal': 'deny',
      'process': 'deny',
      '*location*': 'deny',
      'mcp_my_notes_delete_note': 'deny',
    });
    expect(
      noticesOf(report, MigrationNoticeKind.toolRuleDropped).single.values,
      {'tool': 'ui_status'},
    );
  });

  test('the servers and services', () async {
    expect(
      {for (final server in runtime.mcp.servers) server.name: server.isEnabled},
      {'files': true, 'my-notes': true, 'odd': true},
    );
    // A program waits for the user, with everything it needs.
    final files = runtime.mcp.servers.first;
    expect(files.state, McpConnectionState.needsConsent);
    expect(files.hasCredential, isTrue);
    expect(files.program!.arguments, ['server', '--api-key', r'${API_KEY}']);
    expect(files.program!.variables, {'API_KEY', 'FILES_TOKEN', 'LEVEL'});
    final program = phone.host.secrets.values['mcp_program_files'];
    expect(program, contains('mcp-argument-key-0013'));
    expect(program, contains('mcp-variable-0014'));
    await runtime.mcp.saveProgram(files);
    expect(
      phone.host.secrets.values['mcp_program_files'],
      allOf(contains('mcp-argument-key-0013'), contains('mcp-variable-0014')),
    );
    expect(runtime.mcp.servers.first.state, McpConnectionState.needsLinux);
    // The runtime takes the token for this address.
    expect(
      runtime.mcp.servers
          .singleWhere((server) => server.name == 'my-notes')
          .hasCredential,
      isTrue,
    );
    expect(noticesOf(report, MigrationNoticeKind.mcpServerAsks).single.values, {
      'server': 'files',
    });
    expect(noticesOf(report, MigrationNoticeKind.mcpServerOff), isEmpty);
    expect(runtime.mcp.servers.last.headers, {'x-token'});
    expect(
      phone.host.secrets.values['mcp_headers_odd'],
      contains(realisticSecrets.last),
    );
    expect(runtime.config.value('web.search_backend'), 'brave');
    expect(
      phone.host.secrets.values,
      containsPair('web_brave', 'brave-key-0012'),
    );
    expect(
      phone.host.secrets.values,
      containsPair('mcp_token_my-notes', 'mcp-bearer-token-0011'),
    );
    expect(
      phone.host.secrets.values,
      containsPair('gateway_version1_token', '3f1c-gateway-token-0010'),
    );
  });

  test('no secret is outside the keychain', () {
    final files = phone.newFiles;
    for (final secret in realisticSecrets) {
      expect(files.contains(secret), isFalse, reason: secret);
      expect(jsonEncode(report.toJson()), isNot(contains(secret)));
    }
  });

  test('the report can be read later', () {
    expect(readMigrationReport(phone.home)!.toJson(), report.toJson());
    expect(readMigrationReport(phone.directory.path), isNull);
  });

  test('a patch of the settings is accepted, so they are valid', () async {
    await runtime.config.patch({
      'channels': {
        'telegram': {'show_progress': true},
      },
      'providers': {
        '192-168-1-20': {'name': 'Mine'},
      },
    });
  });

  test('the old directory did not change', () async {
    final other = UpdatedPhone();
    writeRealisticHome(other.legacy);
    final before = other.legacy.snapshot();
    await other.migrate();
    expect(other.legacy.snapshot(), before);
    expect(LegacyHome.sessions, isNotEmpty);
  });
}
