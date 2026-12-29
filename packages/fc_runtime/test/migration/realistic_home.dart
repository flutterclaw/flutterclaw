import 'package:fc_core/fc_core.dart';

import 'legacy_home.dart';

/// Secrets of [writeRealisticHome]. None of them may turn up outside the
/// keychain.
const List<String> realisticSecrets = [
  'sk-or-v1-first-account-key-0001',
  'sk-or-v1-second-account-key-0002',
  'sk-plain-openai-key-0003',
  'AKIAIOSFODNN7EXAMPLE',
  'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
  'sk-local-proxy-key-0004',
  'profile-key-0005',
  '123456:telegram-bot-token-0006',
  'discord-bot-token-0007',
  'xoxb-slack-bot-token-0008',
  'xapp-slack-app-token-0009',
  '3f1c-gateway-token-0010',
  'mcp-bearer-token-0011',
  'brave-key-0012',
  'mcp-header-token-0013',
];

const String luna = '6f1d2c3b-aaaa-4bbb-8ccc-000000000001';
const String chef = '6f1d2c3b-aaaa-4bbb-8ccc-000000000002';
const String otherChef = '6f1d2c3b-aaaa-4bbb-8ccc-000000000003';

/// A home somebody used for months, with everything version 1 could store.
void writeRealisticHome(LegacyHome home) {
  final [
    openRouter,
    openRouterWork,
    openAi,
    awsKey,
    awsSecret,
    proxy,
    profile,
    telegram,
    discord,
    slackBot,
    slackApp,
    gateway,
    mcp,
    brave,
    mcpHeader,
  ] = realisticSecrets;
  JsonMap agent(String id, String name, String emoji, String model) => {
    'id': id,
    'name': name,
    'emoji': emoji,
    'workspace_path': 'agents/$id',
    'model_name': model,
    'temperature': 0.7,
    'max_tokens': 8192,
    'max_tool_iterations': id == chef ? 8 : 20,
    'restrict_to_workspace': true,
    'created_at': legacyIso(DateTime.utc(2026, 3, 1)),
    'last_used_at': legacyIso(DateTime.utc(2026, 12, 20)),
    'is_default': id == chef,
  };
  home.whatsAppLink('34600000000');
  home.config({
    'agents': {
      'defaults': {
        'workspace': 'workspace',
        'model_name': 'GLM',
        'max_tokens': 8192,
        'temperature': 0.7,
        'max_tool_iterations': 20,
        'auto_compact_enabled': true,
        'auto_compact_threshold': 0.85,
      },
    },
    'model_list': [
      {
        'model_name': 'GLM',
        'model': 'openrouter/z-ai/glm-5.3',
        'provider': 'openrouter',
        'is_free': false,
      },
      {
        'model_name': 'Gemini Flash',
        'model': 'gemini-3.8-flash',
        'provider': 'google',
        'is_free': true,
      },
      {
        'model_name': 'Claude on AWS',
        'model': 'global.anthropic.claude-sonnet-5-6',
        'provider': 'bedrock',
        'is_free': false,
      },
      {
        'model_name': 'Mine',
        'model': 'qwen3',
        'provider': 'custom',
        'api_base': 'http://192.168.1.20:8080/v1/',
        'api_key': proxy,
        'is_free': true,
      },
    ],
    'provider_credentials': {
      'openrouter': {
        'api_key': home.secret('provider_cred_openrouter', openRouter),
      },
      'openrouter:work': {
        'api_key': home.secret('provider_cred_openrouter:work', openRouterWork),
        'label': 'Work',
      },
      'openai': {'api_key': openAi},
      'google': {
        'api_key': r'{"$ref":"secrets/provider_cred_google"}',
        'api_base': 'https://generativelanguage.googleapis.com/v1beta/openai',
      },
      'bedrock': {
        'api_key': home.secret('provider_cred_bedrock', awsKey),
        'aws_secret_key': home.secret(
          'provider_cred_bedrock_aws_secret',
          awsSecret,
        ),
        'aws_region': 'eu-west-1',
        'aws_auth_mode': 'sigv4',
      },
    },
    'channels': {
      'telegram': {
        'enabled': true,
        'token': home.secret('channel_telegram_token', telegram),
        'allow_from': ['100'],
        'dm_policy': 'pairing',
      },
      'discord': {
        'enabled': true,
        'token': home.secret('channel_discord_token', discord),
        'allow_from': <String>[],
        'dm_policy': 'open',
      },
      'whatsapp': {
        'enabled': true,
        'allow_from': <String>[],
        'dm_policy': 'pairing',
      },
      'slack': {
        'enabled': true,
        'bot_token': home.secret('channel_slack_bot_token', slackBot),
        'app_token': home.secret('channel_slack_app_token', slackApp),
        'allow_from': <String>[],
      },
      'signal': {
        'enabled': false,
        'api_url': 'http://192.168.1.5:8080',
        'account': '+15550100',
        'allow_from': ['+15550101'],
      },
    },
    'tools': {
      'web': {
        'brave': {'enabled': true, 'api_key': brave, 'max_results': 5},
        'tavily': {'enabled': false, 'max_results': 5},
        'duckduckgo': {'enabled': true, 'max_results': 5},
        'perplexity': {'enabled': false, 'max_results': 5},
      },
      'disabled': [
        'run_shell_command',
        'get_location',
        'ui_status',
        'mcp_my_notes_delete-note',
      ],
    },
    'heartbeat': {'enabled': true, 'interval': 45},
    'gateway': {
      'host': '0.0.0.0',
      'port': 18800,
      'auto_start': true,
      'token': home.secret('gateway_token', gateway),
      'webhook_enabled': true,
    },
    'onboarding_completed': true,
    'agent_profiles': [
      agent(luna, 'Assistant', '🤖', 'GLM'),
      agent(chef, 'Chef Ñoño', '👩‍🍳', 'Gemini Flash'),
      agent(otherChef, 'Chef Ñoño', '🍳', 'Deleted model'),
    ],
    'active_agent_id': luna,
    'mcp_servers': [
      {
        'id': 'm1',
        'name': 'My Notes',
        'enabled': true,
        'transport_type': 'http',
        'base_url': 'https://mcp.example.com/mcp',
        'bearer_token': mcp,
      },
      {
        'id': 'm2',
        'name': 'Files',
        'enabled': true,
        'transport_type': 'stdio',
        'command': 'npx',
        'args': ['server', '--api-key', 'mcp-argument-key-0013'],
        'env': {'LEVEL': '2', 'FILES_TOKEN': 'mcp-variable-0014'},
      },
      {
        'id': 'm3',
        'name': 'Odd',
        'enabled': true,
        'transport_type': 'sse',
        'base_url': 'https://odd.example.com/sse',
        'headers': {'X-Token': mcpHeader},
      },
    ],
  });
  home.keychain['secret_profile_ap_1'] = profile;
  home
    ..writeJson('auth_profiles.json', [
      {
        'id': 'ap_1',
        'provider': 'openrouter',
        'displayName': 'Spare',
        'enabled': true,
      },
    ])
    ..writeJson('credentials/telegram-allowFrom.json', [
      {'id': '200', 'name': 'Ana'},
      '300',
    ])
    ..writeJson('credentials/telegram-pairing.json', [
      {
        'channel': 'telegram',
        'senderId': '666',
        'senderName': 'Stranger',
        'code': 'ABCDEFGH',
        'createdAt': legacyIso(DateTime.utc(2026, 12, 20)),
      },
    ]);
  _writeWorkspaces(home);
  _writeChats(home);
}

void _writeWorkspaces(LegacyHome home) {
  const first = 'agents/$luna';
  home
    ..write(
      '$first/IDENTITY.md',
      '# Identity\n\nName: **Luna**\nEmoji: 🌙\nVibe: calm\n'
          'Type: Personal AI Assistant\nModel: GLM\n\nBorn on a boat.\n',
    )
    ..write('$first/SOUL.md', '# Soul\n\nI am Luna and I am calm.\n')
    ..write(
      '$first/USER.md',
      '# User\n\nName: Sam\n\n## Food\n- No nuts\n- Likes soup\n'
          '  - tomato most of all\n',
    )
    ..write('$first/TOOLS.md', '# Tools\n\nThe printer is called Bob.\n')
    ..write(
      '$first/HEARTBEAT.md',
      '# Periodic Tasks\n\n- Check the washing machine\n',
    )
    ..write('$first/BOOTSTRAP.md', '# Bootstrap\n\nHello.\n')
    ..write(
      '$first/memory/MEMORY.md',
      '# Memory\n\n${[for (var i = 0; i < 60; i++) '- Fact number $i ${'x' * 40}'].join('\n')}\n',
    )
    ..write(
      '$first/memory/2026-12-01.md',
      '\n\n## 2026-12-01T10:00:00\nBought a bike',
    )
    ..write('$first/notes/list.txt', 'eggs')
    ..write('$first/automation/rules.json', '[]')
    ..write('$first/automation/ideas.txt', 'Water the plants')
    ..write('$first/skills/wishes.txt', 'Fold laundry')
    ..write('$first/sessions/copy.jsonl', '{"type":"message"}\n')
    ..write(
      '$first/skills/tea/SKILL.md',
      '---\nname: tea\ndescription: Make tea\n---\n# Tea\nBoil water.\n',
    )
    ..write('$first/skills/tea/data/kinds.txt', 'green')
    ..write('$first/skills/broken/SKILL.md', '---\nname: [\n---\nBody\n')
    ..writeJson('$first/cron/jobs.json', [
      _job('job-1', 'Morning', 'Say good morning', cron: '0 8 * * 1-5'),
      _job('job-2', 'Water', 'Remind me to drink', seconds: 90),
      _job(
        'job-3',
        'Dentist',
        'Call the dentist',
        once: DateTime.utc(2027, 1, 10, 9),
      ),
      _job(
        'job-4',
        'Past',
        'Too late',
        once: DateTime.utc(2026, 12, 30),
        status: 'running',
      ),
      _job('job-5', 'Friday 13', 'Beware', cron: '0 9 13 * 5'),
      _job('job-6', 'Nonsense', 'Never', cron: 'every day'),
      _job('job-7', 'Off', 'Sleeping', cron: '0 9 * * *', enabled: false),
    ]);
  home
    ..write('agents/$chef/IDENTITY.md', '# Identity\n\n- **Name:** Chef Ñoño\n')
    ..write('agents/$chef/USER.md', '# User\n\n*(Define your preferences)*\n')
    ..writeJson('agents/$chef/cron/jobs.json', [
      _job('job-8', 'Menu', 'Plan the menu', cron: '0 10 * * 0'),
    ])
    ..write('agents/$otherChef/memory/MEMORY.md', '# Memory\n\n');
}

JsonMap _job(
  String id,
  String name,
  String task, {
  String? cron,
  int? seconds,
  DateTime? once,
  bool enabled = true,
  String status = 'success',
}) => {
  'id': id,
  'name': name,
  'task': task,
  'cron_expression': ?cron,
  'interval_seconds': ?seconds,
  'repeat': once == null,
  'enabled': enabled,
  'created_at': legacyIso(DateTime.utc(2026, 11, 1)),
  'last_run_at': legacyIso(DateTime.utc(2026, 12, 20, 8)),
  'next_run_at': legacyIso(once ?? DateTime.utc(2026, 12, 21, 8)),
  'run_count': 12,
  'last_status': status,
};

void _writeChats(LegacyHome home) {
  final entries = <JsonMap>[];
  void add(
    String key,
    DateTime at,
    List<(String, String)> messages, {
    String? title,
    String? model,
  }) {
    final chat = home.transcript(key, at: at);
    for (final (role, text) in messages) {
      chat.message(role, text);
    }
    entries.add(chat.entry(key, title: title, model: model));
  }

  add(
    'webchat:$luna',
    DateTime.utc(2026, 12, 1),
    [('user', 'Plan my garden'), ('assistant', 'With roses?')],
    title: 'Garden plan',
    model: 'Mine',
  );
  add('webchat:$chef', DateTime.utc(2026, 12, 2), [('user', 'A soup')]);
  add('telegram:100', DateTime.utc(2026, 12, 3), [('user', 'From Telegram')]);
  add('telegram:-500', DateTime.utc(2026, 12, 4), [('user', 'In a group')]);
  add('slack:C1', DateTime.utc(2026, 12, 5), [('user', 'In a Slack channel')]);
  add('cron:job-1', DateTime.utc(2026, 12, 20, 8), [
    ('user', 'Scheduled task: Say good morning'),
    ('assistant', 'Good morning'),
  ]);
  add('subagent:webchat:$luna:ab12', DateTime.utc(2026, 12, 1, 1), [
    ('user', 'Find roses'),
    ('assistant', 'Found'),
  ]);
  home.index(entries);
}
