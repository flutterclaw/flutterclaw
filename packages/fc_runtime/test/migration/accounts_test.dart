import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Version 1 sent the key of an account to whatever address stood next to it or
/// next to a model. Whatever answered there still does.
void main() {
  late UpdatedPhone phone;
  setUp(() => phone = UpdatedPhone());

  JsonMap model(
    String name, {
    required String company,
    String? at,
    String? key,
  }) => {
    'model_name': name,
    'model': name.toLowerCase(),
    'provider': company,
    'api_base': ?at,
    if (key != null) 'api_key': phone.legacy.secret('model_$name', key),
  };

  JsonMap account(
    String id,
    String key, {
    String? at,
    JsonMap more = const {},
  }) => {
    'api_key': phone.legacy.secret('provider_cred_$id', key),
    'api_base': ?at,
    ...more,
  };

  /// Moves [accounts] and [models], of which the first is the default one.
  Future<LocalRuntime> moved(
    JsonMap accounts,
    List<JsonMap> models, {
    List<JsonMap> agents = const [],
  }) {
    phone.legacy.config({
      'agents': {
        'defaults': {'model_name': models.first['model_name']},
      },
      'agent_profiles': agents,
      'provider_credentials': accounts,
      'model_list': models,
    });
    return phone.update();
  }

  /// The keys at [provider], in the order in which they are tried.
  List<String> keysAt(String provider) => [
    for (final json
        in tryDecodeJsonObject(phone.host.secrets.values['provider.$provider'])
                ?.objects('credentials') ??
            const <JsonMap>[])
      json.str('secret')!,
  ];

  List<String> modelsOf(LocalRuntime runtime) => [
    '${runtime.models.defaultModel}',
    for (final model in runtime.models.defaultFallbacks ?? const []) '$model',
  ];

  /// What the user hears about accounts and services.
  List<String> told() => [
    for (final MigrationNotice(:kind, :values) in phone.report.notices)
      if (const {
        MigrationNoticeKind.providerOff,
        MigrationNoticeKind.mcpServerOff,
        MigrationNoticeKind.addressNotEncrypted,
        MigrationNoticeKind.secretMissing,
        MigrationNoticeKind.modelUnknown,
      }.contains(kind))
        '${kind.name} $values',
  ];

  test('an account without an address is one at OpenAI', () async {
    final runtime = await moved(
      {'custom': account('custom', 'custom-key-1')},
      [model('Big', company: 'custom')],
    );
    expect(runtime.config.value('providers'), {
      'openai': {'enabled': true},
    });
    expect(modelsOf(runtime), ['openai/big']);
    expect(keysAt('openai'), ['custom-key-1']);
    expect(told(), isEmpty);
    expect(phone.report.counts.providers, 1);
  });

  test('Bedrock answers in the region of the account', () async {
    String at(String region) => 'https://bedrock-runtime.$region.amazonaws.com';
    // The user has changed the region after adding the first model.
    final runtime = await moved(
      {
        'bedrock': account(
          'bedrock',
          'aws-key-1',
          at: at('eu-central-1'),
          more: {
            'aws_region': 'eu-central-1',
            'aws_auth_mode': 'sigv4',
            'aws_secret_key': 'aws-secret-1',
          },
        ),
      },
      [
        model('Claude', company: 'bedrock', at: at('us-west-2')),
        model('Nova', company: 'bedrock', at: at('eu-central-1')),
        model('Nowhere', company: 'bedrock'),
      ],
    );
    expect(runtime.config.value('providers'), {
      'bedrock': {
        'enabled': true,
        'base_url': at('eu-central-1'),
        'region': 'eu-central-1',
      },
    });
    expect(modelsOf(runtime), [
      'bedrock/claude',
      'bedrock/nova',
      'bedrock/nowhere',
    ]);
    expect(keysAt('bedrock'), ['aws-key-1:aws-secret-1']);
  });

  test('a model at another address keeps the key of its account', () async {
    final runtime = await moved(
      {
        'custom': account(
          'custom',
          'proxy-key-1',
          at: 'https://a.example.com/v1',
        ),
        'groq': account('groq', 'groq-key-1'),
      },
      [
        model('Path', company: 'custom', at: 'https://a.example.com/openai/v1'),
        model('Host', company: 'custom', at: 'https://b.example.com/v1'),
        model('Home', company: 'groq', at: 'http://192.168.1.9:4000/v1'),
        model(
          'Own',
          company: 'custom',
          at: 'https://c.example.com',
          key: 'own-key-1',
        ),
        model('Nobody', company: 'xai', at: 'https://d.example.com/v1'),
      ],
    );
    expect(modelsOf(runtime), [
      'a-example-com-2/path',
      'b-example-com/host',
      '192-168-1-9/home',
      'c-example-com/own',
      // There was no key to send, and the server may ask for none.
      'd-example-com/nobody',
    ]);
    expect(keysAt('a-example-com'), ['proxy-key-1']);
    expect(keysAt('a-example-com-2'), ['proxy-key-1']);
    expect(keysAt('b-example-com'), ['proxy-key-1']);
    expect(keysAt('192-168-1-9'), ['groq-key-1']);
    expect(keysAt('c-example-com'), ['own-key-1']);
    expect(keysAt('d-example-com'), isEmpty);
    expect(told(), isEmpty);
    expect(phone.report.counts.providers, 7);
  });

  test('a key that is lost is missed wherever it was sent', () async {
    final accounts = {
      'openai': account('openai', 'lost-key-1', at: 'https://a.example.com/v1'),
    };
    phone.legacy.keychain.clear();
    await moved(accounts, [
      model('Big', company: 'openai', at: 'https://a.example.com/v1'),
      model('Small', company: 'openai', at: 'https://b.example.com/v1'),
      model('Tiny', company: 'openai', at: 'https://b.example.com/v1/'),
    ]);
    expect(told(), [
      for (final id in ['a-example-com', 'b-example-com'])
        'secretMissing {kind: provider, name: $id}',
    ]);
    expect(phone.report.counts.providers, 0);
  });

  group('the first key to be tried', () {
    JsonMap agent(String id, String model) => {
      'id': id,
      'name': id,
      'model_name': model,
    };

    test('is that of the model in use', () async {
      await moved(
        {'groq': account('groq', 'account-key')},
        [
          model('Fast', company: 'groq', key: 'fast-key'),
          model('Other', company: 'groq', key: 'other-key'),
        ],
      );
      expect(keysAt('groq'), ['fast-key', 'account-key', 'other-key']);
    });

    test('is that of a model that only an agent uses', () async {
      await moved(
        {
          'groq': account('groq', 'account-key'),
          'openai': account('openai', 'openai-key'),
        },
        [
          model('Big', company: 'openai'),
          model('Fast', company: 'groq', key: 'fast-key'),
        ],
        agents: [agent('a', 'Big'), agent('b', 'Fast')],
      );
      expect(keysAt('groq'), ['fast-key', 'account-key']);
      expect(keysAt('openai'), ['openai-key']);
    });

    test('is that of the account when the first agent goes with it', () async {
      await moved(
        {'groq': account('groq', 'account-key')},
        [
          model('Small', company: 'groq'),
          model('Fast', company: 'groq', key: 'fast-key'),
        ],
        agents: [agent('a', 'Small'), agent('b', 'Fast')],
      );
      expect(keysAt('groq'), ['account-key', 'fast-key']);
    });
  });

  test('a server on the internet goes on without encryption', () async {
    final runtime = await moved(
      {
        'custom': account(
          'custom',
          'rented-key-1',
          at: 'http://8.8.8.8:8000/v1',
          more: {'label': 'Rented'},
        ),
        // Nobody needs a key for this one.
        'ollama': {
          'api_key': '',
          'api_base': 'http://llm.example.com:11434/v1',
        },
      },
      [model('Big', company: 'custom'), model('Small', company: 'ollama')],
    );
    expect(modelsOf(runtime), ['8-8-8-8/big', 'llm-example-com/small']);
    expect(keysAt('8-8-8-8'), ['rented-key-1']);
    final accounts = {
      for (final account in runtime.models.providers) account.id: account,
    };
    expect(accounts['8-8-8-8']!.isConfigured, isTrue);
    expect(accounts['llm-example-com']!.isConfigured, isTrue);
    expect(told(), [
      for (final id in ['8-8-8-8', 'llm-example-com'])
        'addressNotEncrypted {kind: provider, name: $id}',
    ]);
    expect(phone.report.counts.providers, 2);
  });

  test('names of the home network need no encryption', () async {
    const names = ['nas.fritz.box', 'pc.home', 'mac.localdomain', 'nas.lan'];
    final runtime = await moved(
      {
        for (final name in names)
          'custom:$name': account(
            'custom:$name',
            'key-of-$name',
            at: 'http://$name:11434/v1',
          ),
      },
      [for (final name in names) model(name, company: 'custom:$name')],
    );
    for (final account in runtime.models.providers) {
      final isMoved = names.contains(account.baseUrl.host);
      expect(account.isLocal && account.isConfigured, isMoved);
    }
    expect(modelsOf(runtime), hasLength(names.length));
    expect(told(), isEmpty);
  });

  test('an address nobody can use says why', () async {
    await moved(
      {
        'custom:a': account(
          'custom:a',
          'k1',
          at: 'https://a.example.com/v1?v=2',
        ),
        'custom:b': account(
          'custom:b',
          'k2',
          at: 'https://me:pw@b.example.com',
        ),
        'custom:c': account('custom:c', 'k3', at: 'c.example.com/v1'),
      },
      [model('Big', company: 'custom:a')],
    );
    expect(told(), [
      'providerOff {name: a-example-com, reason: query}',
      'providerOff {name: b-example-com, reason: password}',
      'providerOff {name: custom, reason: noAddress}',
    ]);
    expect(phone.newFiles, isNot(contains('me:pw')));
  });

  test('MCP servers go on without encryption', () async {
    phone.legacy.config({
      'mcp_servers': [
        {
          'name': 'Rented',
          'base_url': 'http://mcp.example.com:8000/mcp',
          'bearer_token': phone.legacy.secret('mcp_rented', 'rented-token-1'),
          'headers': {'X-Team': 'red'},
        },
        {'name': 'Open', 'base_url': 'http://8.8.8.8/mcp'},
        {
          'name': 'Router',
          'base_url': 'http://nas.fritz.box/mcp',
          'bearer_token': 'router-token-1',
        },
        {'name': 'Off', 'base_url': 'http://8.8.4.4/mcp', 'enabled': false},
      ],
    });
    final runtime = await phone.update();
    final servers = {for (final it in runtime.mcp.servers) it.name: it};
    expect(
      {for (final it in servers.values) it.name: it.isEnabled},
      {'off': false, 'open': true, 'rented': true, 'router': true},
    );
    expect(servers['rented']!.hasCredential, isTrue);
    expect(servers['rented']!.headers, {'x-team'});
    expect(servers['router']!.hasCredential, isTrue);
    expect(phone.host.secrets.values['mcp_token_rented'], 'rented-token-1');
    expect(told(), [
      for (final name in ['rented', 'open'])
        'addressNotEncrypted {kind: mcp, name: $name}',
    ]);
    expect(phone.report.counts.mcpServers, 3);
  });
}
