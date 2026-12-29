import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'realistic_home.dart';
import 'support.dart';

void main() {
  group('settings that make no sense', () {
    for (final (name, text) in [
      ('empty', ''),
      ('not JSON', '{"agent_profiles": ['),
      ('a list', '[]'),
      ('binary', String.fromCharCodes(List.generate(300, (i) => i % 256))),
      ('nested', '${'[' * 100000}${']' * 100000}'),
      (
        'wrong types',
        jsonEncode({
          for (final key in [
            'agents',
            'model_list',
            'channels',
            'tools',
            'heartbeat',
            'gateway',
            'agent_profiles',
            'provider_credentials',
            'mcp_servers',
            'email_accounts',
          ])
            key: 5,
        }),
      ),
      (
        'odd values',
        jsonEncode({
          'agents': {
            'defaults': {
              'max_tool_iterations': -5,
              'auto_compact_threshold': 1e300,
              'model_name': '',
            },
          },
          'agent_profiles': [
            null,
            <String, Object?>{},
            {'id': '', 'name': 'x'},
            {'id': '../..', 'name': '../../etc', 'workspace_path': '..'},
            {'id': 'd', 'name': '', 'created_at': 'yesterday'},
            {'id': 'd', 'name': '\u202e\u0000', 'max_tool_iterations': 1e300},
            {'id': 'e', 'name': 'default', 'model_name': 5},
            {'id': 'f', 'name': 'main', 'emoji': 'x' * 5000},
          ],
          'model_list': [
            null,
            {'model': 'a', 'api_base': 'ftp://x'},
            {'model': 'b', 'api_base': '::::', 'api_key': 'k'},
            {'model': 'c', 'provider': ':', 'api_key': 'k'},
          ],
          'provider_credentials': {
            '': {'api_key': 'k'},
            'custom': {'api_base': 'http://public.example.com/v1?key=1'},
            'openai:x': {'api_key': r'{"$ref":"env:KEY"}'},
            'groq': {'api_key': 7, 'api_base': 'https://user:pw@h.example/v1'},
            'bedrock': {'api_key': 'a', 'aws_region': '../x'},
          },
          'channels': {
            'telegram': {'enabled': 'yes', 'allow_from': 'all'},
            'discord': {
              'enabled': true,
              'token': 't',
              'dm_policy': 'whatever',
              'allow_from': [null, '*', 5, ''],
            },
            'signal': {'enabled': true, 'api_url': 5},
          },
          'gateway': {'host': 5, 'port': 1e9, 'token': 5},
          'tools': {
            'disabled': [null, '*', 'x' * 500, 'run_shell_command'],
            'web': <Object?>[],
          },
          'heartbeat': {'interval': -1},
          'mcp_servers': [
            null,
            <String, Object?>{},
            {
              'name': '../x',
              'base_url': 'https://a.example/?token=sk-12345678901234567890',
            },
            {'name': '../x', 'base_url': 'http://public.example.com/'},
          ],
        }),
      ),
    ]) {
      test(name, () async {
        final phone = UpdatedPhone();
        phone.legacy
          ..write('config.json', text)
          ..write('auth_profiles.json', text)
          ..write('agents/x/SOUL.md', 'Found by its directory')
          ..write('workspace/cron/jobs.json', text)
          ..write('credentials/telegram-allowFrom.json', text)
          ..write('${LegacyHome.sessions}/old.json', text)
          ..write('${LegacyHome.sessions}/sessions.json', text)
          ..transcript('webchat:default').user('Still here');
        await phone.migrate();
        final runtime = await phone.open();
        expect(sessionsOf(runtime).single.preview, 'Still here');
        final ids = runtime.agents.all.map((agent) => agent.id);
        expect(ids.toSet(), hasLength(ids.length));
        expect(ids, everyElement(matches(r'^[a-z0-9][a-z0-9_-]{0,63}$')));
        final channels = asJsonMap(runtime.config.value('channels')) ?? {};
        expect(
          channels.keys.map((id) => channels.object(id)!['dm_policy']),
          everyElement('ask'),
        );
        final off = asJsonMap(runtime.config.value('providers')) ?? {};
        for (final id in off.keys) {
          final url = '${off.object(id)!['base_url'] ?? 'https://'}';
          if (url.startsWith('http://')) {
            expect(off.object(id)!['enabled'], isFalse);
          }
        }
        expect(phone.newFiles, isNot(contains('sk-1234567890')));
      });
    }
  });

  test('the copy of the settings stands in for damaged ones', () async {
    final phone = UpdatedPhone();
    writeRealisticHome(phone.legacy);
    final config = File(p.join(phone.legacy.path, 'config.json'));
    config.copySync('${config.path}.bak');
    config.writeAsStringSync('{"agents": {');
    final report = await phone.migrate();
    expect(report!.counts.agents, 3);
    expect(
      noticesOf(report, MigrationNoticeKind.settingsDamaged).single.values,
      {'recovered': true},
    );
  });

  test('whoever kept it from starting by itself is left in peace', () async {
    for (final (startsAlone, mode) in [(false, 'open'), (null, 'auto')]) {
      final phone = UpdatedPhone();
      phone.legacy.config({
        'gateway': {'auto_start': ?startsAlone},
      });
      final runtime = await phone.update();
      expect(runtime.config.value('energy.mode'), mode);
      expect(runtime.config.value('energy.reliability'), 'auto');
    }
  });

  test('only a limit that the user chose stays one', () async {
    final phone = UpdatedPhone();
    // 40 came with the installation, 20 with every agent added later.
    phone.legacy.config({
      'agent_profiles': [
        for (final turns in [40, 20, 7])
          {
            'id': 'agent-$turns',
            'name': 'Agent $turns',
            'max_tool_iterations': turns,
          },
      ],
    });
    final runtime = await phone.update();
    expect(runtime.agents.all.map((agent) => agent.maxTurns), [120, 120, 21]);
  });

  group('the other models take over as before', () {
    JsonMap model(String name, {String? company, String key = ''}) => {
      'model_name': name,
      'model': name,
      'provider': company ?? 'openai',
      if (key.isNotEmpty) 'api_key': key,
    };

    test('in their order, for each agent without its own', () async {
      final phone = UpdatedPhone();
      phone.legacy.config({
        'agents': {
          'defaults': {'model_name': 'first'},
        },
        'model_list': [
          model('second', key: 'k1'),
          model('first', key: 'k1'),
          model('third', company: 'deepseek', key: 'k2'),
          model('keyless', company: 'groq'),
        ],
        'agent_profiles': [
          {'id': 'a', 'name': 'A', 'model_name': 'first'},
          {'id': 'b', 'name': 'B', 'model_name': 'third'},
        ],
      });
      final runtime = await phone.update();
      expect(runtime.config.value('model.fallbacks'), [
        'openai/second',
        'deepseek/third',
      ]);
      final [a, b] = runtime.agents.all;
      expect(a.fallbacks, isNull);
      expect(b.fallbacks!.map((ref) => '$ref'), [
        'openai/second',
        'openai/first',
      ]);
    });

    test('of a single one, nobody decided anything', () async {
      final phone = UpdatedPhone();
      phone.legacy.config({
        'agents': {
          'defaults': {'model_name': 'first'},
        },
        'model_list': [model('first', key: 'k1')],
      });
      final runtime = await phone.update();
      expect(runtime.models.defaultFallbacks, isNull);
    });
  });

  for (final (old, voice) in [
    ('Kore', 'Kore'),
    ('Puck', null), // Came with the installation.
    ('Shimmer', null),
    ('../x', null),
  ]) {
    test('the voice of calls: $old', () async {
      final phone = UpdatedPhone();
      phone.legacy.config({
        'agents': {
          'defaults': {'live_voice_name': old},
        },
      });
      final runtime = await phone.update();
      expect(runtime.config.value('voice_call.voice'), voice);
    });
  }

  for (final (old, model) in [
    ('gemini-3.1-flash-live-preview', 'gemini-3.1-flash-live-preview'),
    (
      'google/gemini-2.5-flash-preview-native-audio-dialog',
      'gemini-2.5-flash-native-audio-preview-12-2025',
    ),
    ('something-else', null),
  ]) {
    test('the model of calls: $old', () async {
      final phone = UpdatedPhone();
      phone.legacy.config({
        'agents': {
          'defaults': {'live_voice_model_id': old, 'live_voice_name': 'Puck'},
        },
      });
      final runtime = await phone.update();
      expect(runtime.config.value('voice_call.model'), model);
      expect(runtime.config.value('voice_call.voice'), isNull);
    });
  }

  for (final (company, address) in [
    ('zhipu', 'https://open.bigmodel.cn/api/paas/v4'),
    ('volcengine', 'https://ark.cn-beijing.volces.com/api/v3'),
    ('qwen', 'https://dashscope.aliyuncs.com/compatible-mode/v1'),
  ]) {
    test(
      'a model of $company that was written by hand still answers',
      () async {
        final phone = UpdatedPhone();
        phone.legacy.config({
          'agents': {
            'defaults': {'model_name': 'mine'},
          },
          'model_list': [
            {
              'model_name': 'mine',
              'model': '$company/some-model',
              'provider': company,
              'api_key': 'key-of-$company',
            },
          ],
        });
        final runtime = await phone.update();
        final model = runtime.models.defaultModel!;
        expect(model.model, 'some-model');
        final view = runtime.models.providers.firstWhere(
          (view) => view.id == model.provider,
        );
        expect('${view.baseUrl}', address);
        expect(view.isConfigured, isTrue);
        expect(phone.host.secrets.values.values.join(), contains(company));
      },
    );
  }

  test('variety and length of answers stay when the user chose them', () async {
    final phone = UpdatedPhone();
    phone.legacy.config({
      'agent_profiles': [
        {'id': 'a', 'name': 'A', 'temperature': 0.7, 'max_tokens': 8192},
        {'id': 'b', 'name': 'B', 'temperature': 0.2, 'max_tokens': 2000},
      ],
    });
    final runtime = await phone.update();
    expect(
      runtime.agents.all.map(
        (agent) => (agent.temperature, agent.maxOutputTokens),
      ),
      [(null, null), (0.2, 2000)],
    );
  });

  test('a first conversation that was not finished goes on', () async {
    final phone = UpdatedPhone();
    phone.legacy
      ..config({
        'agent_profiles': [
          for (final id in ['ana', 'ben', 'cleo'])
            {'id': id, 'name': id, 'workspace_path': 'agents/$id'},
        ],
        'active_agent_id': 'ana',
      })
      ..write('agents/ana/BOOTSTRAP.md', '# Bootstrap\n\nHello.\n')
      ..write('agents/ben/BOOTSTRAP.md', ' \n')
      ..write('agents/cleo/SOUL.md', 'You are Cleo.')
      ..transcript('webchat:ana').user('Hi');
    final runtime = await phone.update();
    expect(
      {for (final agent in runtime.agents.all) agent.name: agent.isNew},
      {'ana': true, 'ben': false, 'cleo': false},
    );

    await runtime.models.connect('fake', apiKey: 'test-key');
    phone.model.says('Where were we?');
    final end = runtime.events.firstWhere((event) => event is TurnCompleted);
    final admission = await runtime.prompts.beginFirstConversation(
      runtime.agents.defaultAgent.id,
    );
    await end;
    expect(transcriptOf(runtime, admission!.sessionId), [
      'assistant: Where were we?',
    ]);
    expect(
      phone.model.requests.single.messages.single.text,
      contains('never finished getting to know each other'),
    );
  });

  test('of two agents with the same id the first one has the chats', () async {
    final phone = UpdatedPhone();
    phone.legacy
      ..config({
        'agent_profiles': [
          {'id': 'a', 'name': 'First'},
          {'id': 'a', 'name': 'Second'},
        ],
      })
      ..transcript('webchat:a').user('Hi');
    final runtime = await phone.update();
    expect(runtime.agents.all.map((agent) => agent.name), ['First', 'Second']);
    expect(sessionsOf(runtime).single.agentId, 'default');
  });

  test('Discord may have had chats on servers, so the user is told', () async {
    final phone = UpdatedPhone();
    phone.legacy
      ..config({
        'channels': {
          'discord': {'enabled': true, 'token': 'abc'},
        },
      })
      ..transcript('discord:77').user('Hi');
    final runtime = await phone.update();
    expect(
      noticesOf(
        readMigrationReport(phone.home)!,
        MigrationNoticeKind.channelGroupsGoOn,
      ).single.values,
      {'channel': 'discord'},
    );
    // The first message there tells whether it is a group.
    expect(runtime.config.value('channels.discord.groups'), isNull);
    expect(runtime.storage.read('channels.discord.old_groups'), '["77"]');
  });

  test('a list of people counts in the groups of Slack too', () async {
    final phone = UpdatedPhone();
    phone.legacy
      ..config({
        'channels': {
          'slack': {
            'enabled': true,
            'bot_token': 'abc',
            'app_token': 'def',
            'allow_from': ['U1'],
          },
        },
      })
      ..transcript('slack:C7').user('Hi');
    final runtime = await phone.update();
    expect(runtime.config.value('channels.slack.groups'), {
      'C7': {
        'enabled': true,
        'require_mention': false,
        'allow_from': ['U1'],
      },
    });
  });

  group('the gateway', () {
    Future<(LocalRuntime, Set<MigrationNoticeKind>)> update(
      JsonMap gateway,
    ) async {
      final phone = UpdatedPhone();
      phone.legacy.config({'gateway': gateway});
      final runtime = await phone.update();
      final report = readMigrationReport(phone.home)!;
      return (runtime, {for (final notice in report.notices) notice.kind});
    }

    const token = 'a-token-of-version-1';

    test('stays open to the network where it was', () async {
      final (runtime, notices) = await update({
        'host': '0.0.0.0',
        'port': 18789,
        'token': token,
      });
      expect(runtime.config.value('gateway.lan'), isTrue);
      expect(runtime.config.value('gateway.openclaw_port'), 18789);
      expect(notices, contains(MigrationNoticeKind.gatewayStaysOpen));
    });

    test('was never open to it without a key', () async {
      final (runtime, notices) = await update({'host': '0.0.0.0'});
      expect(runtime.config.value('gateway.lan'), isFalse);
      expect(notices, isNot(contains(MigrationNoticeKind.gatewayStaysOpen)));
    });

    test('takes tasks unless somebody turned that off', () async {
      final (usual, _) = await update({'token': token});
      expect(usual.config.value('gateway.peer_api'), isTrue);
      expect(usual.config.value('gateway.lan'), isFalse);
      final (off, _) = await update({'token': token, 'webhook_enabled': false});
      expect(off.config.value('gateway.peer_api'), isFalse);
    });

    test('says that a key is too short to go on with', () async {
      final (_, short) = await update({'token': 'fifteen-letters'});
      expect(short, contains(MigrationNoticeKind.gatewayKeyTooShort));
      final (_, long) = await update({'token': 'sixteen-letters.'});
      expect(long, isNot(contains(MigrationNoticeKind.gatewayKeyTooShort)));
    });
  });

  test('people who were let in keep the names they had', () async {
    final phone = UpdatedPhone();
    phone.legacy
      ..config({
        'channels': {
          'telegram': {'enabled': true, 'token': 'abc'},
        },
      })
      ..writeJson('credentials/telegram-allowFrom.json', [
        {'id': '7', 'name': 'Ana\nRuiz'},
        {'id': '8', 'name': ''},
        '9',
      ]);
    final runtime = await phone.update();
    expect(runtime.config.value('channels.telegram.allow_from'), [
      '7',
      '8',
      '9',
    ]);
    // Where the channels look for them.
    expect(runtime.storage.read('channels.telegram.names'), '{"7":"Ana Ruiz"}');
  });

  test('a phone that was never set up has nothing to report', () async {
    final phone = UpdatedPhone()
      ..legacy.config({
        'agents': {
          'defaults': {'model_name': 'gpt-4o'},
        },
        'model_list': <Object?>[],
        'agent_profiles': [
          {
            'id': 'a',
            'name': 'Assistant',
            'workspace_path': 'agents/a',
            'model_name': 'gpt-4o',
          },
        ],
      })
      ..legacy.write('agents/a/memory/MEMORY.md', '# Memory\n\n');
    expect((await phone.migrate())!.notices, isEmpty);
  });

  test('a tool that was turned off stays off under its new name', () async {
    // The names the app gives its tools now.
    const successors = {
      'edit_file': ['patch'],
      'write_file': ['patch', 'write_file'],
      'web_browse': ['web_extract', 'browser_navigate', 'browser_act'],
      'pick_image_to_workspace': ['files_from_user'],
      'get_location': ['location'],
      'health_status': ['health', 'activity'],
      'ui_screenshot': ['screen'],
      'send_notification': ['notify'],
      'http_request': ['http_request', 'web_download'],
      'share_content': ['share', 'compose'],
      'run_shortcut': ['run_shortcut'],
      'device_status': ['phone_status'],
      'open_external_uri': ['open'],
      'ui_launch_app': ['open', 'screen'],
      'ui_tap': ['screen'],
      'schedule_reminder': ['notify', 'reminders', 'alarm'],
      'pdf': ['pdf'],
      'mcp_a__b_read.all': ['mcp_a_b_read_all'],
    };
    for (final MapEntry(key: old, value: names) in successors.entries) {
      final phone = UpdatedPhone()
        ..legacy.config({
          'tools': {
            'disabled': [old],
          },
          'mcp_servers': [
            {'name': 'A  B', 'base_url': 'https://a.example/mcp'},
          ],
        });
      await phone.migrate();
      final runtime = await phone.open();
      final rules = ToolRules.parse(runtime.config.value('approvals.tools'));
      for (final name in names) {
        expect(
          rules.effectOn(
            ToolDescriptor(
              name: name,
              description: '',
              parameters: const {},
              toolset: 'device',
            ),
          ),
          RuleEffect.deny,
          reason: '$old is $name now',
        );
      }
    }
  });

  test(
    'one small tool that was turned off takes no whole tool along',
    () async {
      JsonMap steps(String action) => {
        'action': 'do',
        'steps': [
          {'action': 'tap', 'element': 1},
          {'action': action, 'text': 'x'},
        ],
      };
      final all = <String, (String, List<JsonMap> off, List<JsonMap> on)>{
        'camera_record_video': (
          'camera',
          [
            {'action': 'take', 'video': true},
            {'action': 'take', 'video': 'true'},
          ],
          [
            {'action': 'take'},
            {'action': 'scan'},
          ],
        ),
        'camera_take_photo': (
          'camera',
          [
            {'action': 'take'},
            {'action': ' snap'},
          ],
          [
            {'action': 'pick'},
          ],
        ),
        'calendar_create_event': (
          'calendar',
          [
            {'action': 'create'},
            {'action': 'update'},
          ],
          [
            {'action': 'events'},
          ],
        ),
        'clipboard_read': (
          'clipboard',
          [
            {'action': 'read'},
          ],
          [
            {'action': 'write', 'text': 'read'},
          ],
        ),
        'skill_remove': (
          'skill_manage',
          [
            {
              'operations': [
                {'name': 'a', 'action': 'delete'},
              ],
            },
          ],
          [
            {
              'operations': [
                {'name': 'delete', 'action': 'create'},
              ],
            },
          ],
        ),
        'ui_type_text': (
          'screen',
          [
            {'action': 'type', 'text': 'x'},
            steps('type'),
            steps(' type '),
          ],
          [
            {'action': 'tap', 'element': 1},
            {'action': 'look', 'picture': true},
            steps('swipe'),
          ],
        ),
        'ui_batch_actions': (
          'screen',
          [steps('wait')],
          [
            {'action': 'type', 'text': 'x'},
          ],
        ),
        'media_control': (
          'media',
          [
            {'action': 'volume'},
          ],
          [
            {'action': 'play', 'path': 'a.mp3'},
          ],
        ),
      };
      for (final MapEntry(key: old, value: (name, off, on)) in all.entries) {
        final phone = UpdatedPhone()
          ..legacy.config({
            'tools': {
              'disabled': [old],
            },
          });
        await phone.migrate();
        final runtime = await phone.open();
        final rules = ToolRules.parse(runtime.config.value('approvals.tools'));
        final tool = ToolDescriptor(
          name: name,
          description: '',
          parameters: const {},
          toolset: name,
        );
        expect(rules.effectOn(tool), isNull, reason: old);
        for (final call in off) {
          expect(rules.effectOn(tool, call), RuleEffect.deny, reason: '$call');
        }
        for (final call in on) {
          expect(rules.effectOn(tool, call), isNull, reason: '$old: $call');
        }
      }
    },
  );

  test('email accounts keep their servers and passwords', () async {
    final phone = UpdatedPhone();
    JsonMap account(String id, String address, [String? imap]) => {
      'id': id,
      'label': 'Private',
      'email': address,
      'smtp_host': 'smtp.example.com',
      'smtp_port': 587,
      'smtp_ssl': true,
      'imap_host': imap ?? 'imap.example.com',
      'imap_port': 993,
      'imap_ssl': true,
    };
    phone.legacy
      ..keychain['secret_email_1'] = 'test-password'
      ..config({
        'email_accounts': [
          account('1', 'me@example.com'),
          account('2', 'work@example.com'),
          account('3', 'odd@example.com', 'https://imap.example.com/x'),
        ],
        'tools': {
          'disabled': ['email_read'],
        },
      });
    final report = await phone.migrate();
    final runtime = await phone.open();

    final [private, work] = runtime.mail.accounts;
    expect(private.address, 'me@example.com');
    expect('${private.imap} ${private.smtp}', contains('smtp.example.com:587'));
    expect(private.smtp.startsPlain, isTrue);
    expect(private.hasPassword, isTrue);
    expect(work.hasPassword, isFalse);
    expect(phone.host.secrets.values.values, contains('test-password'));
    expect(phone.newFiles, isNot(contains('test-password')));
    expect(
      noticesOf(report!, MigrationNoticeKind.secretMissing).single.values,
      {'kind': 'email', 'name': 'work@example.com'},
    );
    expect(
      noticesOf(report, MigrationNoticeKind.mailAccountUnusable).single.values,
      {'account': 'odd@example.com'},
    );
    expect(runtime.config.value('approvals.tools'), {
      'email(action=read)': 'deny',
      'email(action=search)': 'deny',
    });
  });
}
