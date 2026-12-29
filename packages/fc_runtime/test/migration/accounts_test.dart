import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'accounts_phone.dart';
import 'support.dart';

/// Version 1 sent the key of an account to whatever address stood next to it or
/// next to a model. Whatever answered there still does.
void main() {
  late AccountsPhone old;
  late UpdatedPhone phone;
  setUp(() {
    old = AccountsPhone();
    phone = old.phone;
  });

  test('an account without an address is one at OpenAI', () async {
    final runtime = await old.moved(
      {'custom': old.account('custom', 'custom-key-1')},
      [old.model('Big', company: 'custom')],
    );
    expect(runtime.config.value('providers'), {
      'openai': {'enabled': true},
    });
    expect(old.modelsOf(runtime), ['openai/big']);
    expect(old.keysAt('openai'), ['custom-key-1']);
    expect(old.told(), isEmpty);
    expect(phone.report.counts.providers, 1);
  });

  test('Bedrock answers in the region of the account', () async {
    String at(String region) => 'https://bedrock-runtime.$region.amazonaws.com';
    // The user has changed the region after adding the first model.
    final runtime = await old.moved(
      {
        'bedrock': old.account(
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
        old.model('Claude', company: 'bedrock', at: at('us-west-2')),
        old.model('Nova', company: 'bedrock', at: at('eu-central-1')),
        old.model('Nowhere', company: 'bedrock'),
      ],
    );
    expect(runtime.config.value('providers'), {
      'bedrock': {
        'enabled': true,
        'base_url': at('eu-central-1'),
        'region': 'eu-central-1',
      },
    });
    expect(old.modelsOf(runtime), [
      'bedrock/claude',
      'bedrock/nova',
      'bedrock/nowhere',
    ]);
    expect(old.keysAt('bedrock'), ['aws-key-1:aws-secret-1']);
  });

  test('a model at another address keeps the key of its account', () async {
    final runtime = await old.moved(
      {
        'custom': old.account(
          'custom',
          'proxy-key-1',
          at: 'https://a.example.com/v1',
        ),
        'groq': old.account('groq', 'groq-key-1'),
      },
      [
        old.model(
          'Path',
          company: 'custom',
          at: 'https://a.example.com/openai/v1',
        ),
        old.model('Host', company: 'custom', at: 'https://b.example.com/v1'),
        old.model('Home', company: 'groq', at: 'http://192.168.1.9:4000/v1'),
        old.model(
          'Own',
          company: 'custom',
          at: 'https://c.example.com',
          key: 'own-key-1',
        ),
        old.model('Nobody', company: 'xai', at: 'https://d.example.com/v1'),
      ],
    );
    expect(old.modelsOf(runtime), [
      'a-example-com-2/path',
      'b-example-com/host',
      '192-168-1-9/home',
      'c-example-com/own',
      // There was no key to send, and the server may ask for none.
      'd-example-com/nobody',
    ]);
    expect(old.keysAt('a-example-com'), ['proxy-key-1']);
    expect(old.keysAt('a-example-com-2'), ['proxy-key-1']);
    expect(old.keysAt('b-example-com'), ['proxy-key-1']);
    expect(old.keysAt('192-168-1-9'), ['groq-key-1']);
    expect(old.keysAt('c-example-com'), ['own-key-1']);
    expect(old.keysAt('d-example-com'), isEmpty);
    expect(old.told(), isEmpty);
    expect(phone.report.counts.providers, 7);
  });

  test('a key that is lost is missed wherever it was sent', () async {
    final accounts = {
      'openai': old.account(
        'openai',
        'lost-key-1',
        at: 'https://a.example.com/v1',
      ),
    };
    phone.legacy.keychain.clear();
    await old.moved(accounts, [
      old.model('Big', company: 'openai', at: 'https://a.example.com/v1'),
      old.model('Small', company: 'openai', at: 'https://b.example.com/v1'),
      old.model('Tiny', company: 'openai', at: 'https://b.example.com/v1/'),
    ]);
    expect(old.told(), [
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
      await old.moved(
        {'groq': old.account('groq', 'account-key')},
        [
          old.model('Fast', company: 'groq', key: 'fast-key'),
          old.model('Other', company: 'groq', key: 'other-key'),
        ],
      );
      expect(old.keysAt('groq'), ['fast-key', 'account-key', 'other-key']);
    });

    test('is that of a model that only an agent uses', () async {
      await old.moved(
        {
          'groq': old.account('groq', 'account-key'),
          'openai': old.account('openai', 'openai-key'),
        },
        [
          old.model('Big', company: 'openai'),
          old.model('Fast', company: 'groq', key: 'fast-key'),
        ],
        agents: [agent('a', 'Big'), agent('b', 'Fast')],
      );
      expect(old.keysAt('groq'), ['fast-key', 'account-key']);
      expect(old.keysAt('openai'), ['openai-key']);
    });

    test('is that of the account when the first agent goes with it', () async {
      await old.moved(
        {'groq': old.account('groq', 'account-key')},
        [
          old.model('Small', company: 'groq'),
          old.model('Fast', company: 'groq', key: 'fast-key'),
        ],
        agents: [agent('a', 'Small'), agent('b', 'Fast')],
      );
      expect(old.keysAt('groq'), ['account-key', 'fast-key']);
    });
  });

  test('a server on the internet goes on without encryption', () async {
    final runtime = await old.moved(
      {
        'custom': old.account(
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
      [
        old.model('Big', company: 'custom'),
        old.model('Small', company: 'ollama'),
      ],
    );
    expect(old.modelsOf(runtime), ['8-8-8-8/big', 'llm-example-com/small']);
    expect(old.keysAt('8-8-8-8'), ['rented-key-1']);
    final accounts = {
      for (final account in runtime.models.providers) account.id: account,
    };
    expect(accounts['8-8-8-8']!.isConfigured, isTrue);
    expect(accounts['llm-example-com']!.isConfigured, isTrue);
    expect(old.told(), [
      for (final id in ['8-8-8-8', 'llm-example-com'])
        'addressNotEncrypted {kind: provider, name: $id}',
    ]);
    expect(phone.report.counts.providers, 2);
  });

  test('names of the home network need no encryption', () async {
    const names = ['nas.fritz.box', 'pc.home', 'mac.localdomain', 'nas.lan'];
    final runtime = await old.moved(
      {
        for (final name in names)
          'custom:$name': old.account(
            'custom:$name',
            'key-of-$name',
            at: 'http://$name:11434/v1',
          ),
      },
      [for (final name in names) old.model(name, company: 'custom:$name')],
    );
    for (final account in runtime.models.providers) {
      final isMoved = names.contains(account.baseUrl.host);
      expect(account.isLocal && account.isConfigured, isMoved);
    }
    expect(old.modelsOf(runtime), hasLength(names.length));
    expect(old.told(), isEmpty);
  });

  test('an address nobody can use says why', () async {
    await old.moved(
      {
        'custom:a': old.account(
          'custom:a',
          'k1',
          at: 'https://a.example.com/v1?v=2',
        ),
        'custom:b': old.account(
          'custom:b',
          'k2',
          at: 'https://me:pw@b.example.com',
        ),
        'custom:c': old.account('custom:c', 'k3', at: 'c.example.com/v1'),
      },
      [old.model('Big', company: 'custom:a')],
    );
    expect(old.told(), [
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
    expect(old.told(), [
      for (final name in ['rented', 'open'])
        'addressNotEncrypted {kind: mcp, name: $name}',
    ]);
    expect(phone.report.counts.mcpServers, 3);
  });
}
