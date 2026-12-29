import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'accounts_phone.dart';

/// Which account, which key and which name a model of version 1 went with.
void main() {
  late AccountsPhone old;
  setUp(() => old = AccountsPhone());

  const a = 'https://a.example.com/v1';
  const b = 'https://b.example.com/v1';
  String bedrock(String region) =>
      'https://bedrock-runtime.$region.amazonaws.com';

  group('a model goes with the account of its company', () {
    Future<List<String>> modelsWith(JsonMap accounts, List<JsonMap> models) =>
        old.moved(accounts, models).then(old.modelsOf);

    test('also when the user had picked another one', () async {
      // Version 1 stored the choice and did not look at it.
      final models = await modelsWith(
        {
          'custom': old.account('custom', 'first-key', at: a),
          'custom:b': old.account('custom:b', 'second-key', at: b),
        },
        [
          old.model('Big', company: 'custom', picked: 'custom:b'),
          old.model('Small', company: 'custom'),
        ],
      );
      expect(models, ['a-example-com/big', 'a-example-com/small']);
      expect(old.keysAt('a-example-com'), ['first-key']);
      expect(old.keysAt('b-example-com'), ['second-key']);
    });

    test('also when that one is gone', () async {
      final models = await modelsWith(
        {
          'custom': old.account('custom', 'first-key', at: a),
          'openai': old.account('openai', 'openai-key'),
        },
        [old.model('Big', company: 'custom', picked: 'custom:b')],
      );
      expect(models, ['a-example-com/big']);
      expect(old.keysAt('openai'), ['openai-key']);
      expect(old.told(), isEmpty);
    });

    test('also at Amazon', () async {
      JsonMap account(String id, String region) => old.account(
        id,
        'key-of-$region',
        at: bedrock(region),
        more: {'aws_region': region, 'aws_auth_mode': 'bearer'},
      );
      final models = await modelsWith(
        {
          'bedrock': account('bedrock', 'us-east-1'),
          'bedrock:eu': account('bedrock:eu', 'eu-west-1'),
        },
        [
          old.model(
            'Claude',
            id: 'us.example.claude-1',
            company: 'bedrock',
            at: bedrock('us-east-1'),
            picked: 'bedrock:eu',
          ),
        ],
      );
      expect(models, ['bedrock/us.example.claude-1']);
      expect(old.keysAt('bedrock'), ['key-of-us-east-1']);
    });

    test('and with the one that was picked if there is no other', () async {
      final models = await modelsWith(
        {'custom:b': old.account('custom:b', 'second-key', at: b)},
        [old.model('Big', company: 'custom', picked: 'custom:b')],
      );
      expect(models, ['b-example-com/big']);
    });
  });

  group('a further key of a company', () {
    Future<void> movedWith(Map<String, String> accounts) => old.moved(
      {
        for (final MapEntry(key: id, value: address) in accounts.entries)
          id: old.account(id, 'key-of-$id', at: address),
      },
      [old.model('Big', company: accounts.keys.first)],
    );

    test('is a reserve where the only account of it is', () async {
      old.addSpare('custom', 'spare-key');
      await movedWith({'custom:b': b});
      expect(old.keysAt('b-example-com'), ['key-of-custom:b', 'spare-key']);
      expect(old.keysAt('openai'), isEmpty);
    });

    for (final (state, accounts) in [
      (
        'the company has no account',
        {'groq': 'https://api.groq.com/openai/v1'},
      ),
      ('its accounts are on two servers', {'custom': a, 'custom:b': b}),
    ]) {
      test('goes nowhere when $state', () async {
        old.addSpare('custom', 'spare-key');
        final runtime = await old.moved(
          {
            for (final MapEntry(key: id, value: address) in accounts.entries)
              id: old.account(id, 'key-of-$id', at: address),
          },
          [old.model('Big', company: accounts.keys.first)],
        );
        expect(runtime.config.value('providers'), isNot(contains('openai')));
        expect(
          old.phone.host.secrets.values.values.join(),
          isNot(contains('spare-key')),
        );
        expect(old.told(), isEmpty);
      });
    }
  });

  group('the name of a model', () {
    for (final (company, address, name, now) in [
      // Groq calls its own models like that, and only those.
      ('groq', null, 'groq/compound', 'groq/groq/compound'),
      ('groq', null, 'openai/some-oss', 'groq/openai/some-oss'),
      ('openrouter', null, 'openrouter/auto', 'openrouter/openrouter/auto'),
      ('openrouter', null, 'openrouter/x/some', 'openrouter/x/some'),
      // It is part of the name wherever somebody else gave it.
      ('custom', a, 'custom/some', 'a-example-com/custom/some'),
      ('custom', a, 'openai/some', 'a-example-com/openai/some'),
      ('anthropic', a, 'anthropic/some', 'a-example-com/anthropic/some'),
      (
        'openai',
        'https://api.groq.com/openai/v1',
        'openai/some-oss',
        'groq/openai/some-oss',
      ),
      // The company itself knows no such model.
      ('openai', null, 'openai/some', 'openai/some'),
      ('google', null, 'google/some', 'gemini/some'),
      ('google', null, 'models/some', 'gemini/some'),
    ]) {
      test('$name with $company at ${address ?? 'home'}', () async {
        final runtime = await old.moved(
          {company: old.account(company, 'some-key', at: address)},
          [old.model('Mine', id: name, company: company)],
        );
        expect(old.modelsOf(runtime), [now]);
      });
    }
  });

  group('the first key to be tried is that of the account in use', () {
    test('when another one stands before it', () async {
      await old.moved(
        {
          'openrouter:work': old.account(
            'openrouter:work',
            'work-key',
            more: {'label': 'Work'},
          ),
          // Removed and entered again since then.
          'openrouter': old.account('openrouter', 'private-key'),
        },
        [old.model('Big', company: 'openrouter')],
      );
      expect(old.keysAt('openrouter'), ['private-key', 'work-key']);
    });

    test('also with the two halves of one for Amazon', () async {
      JsonMap account(String id, String name) => old.account(
        id,
        'id-of-$name',
        at: bedrock('eu-west-1'),
        more: {
          'aws_region': 'eu-west-1',
          'aws_auth_mode': 'sigv4',
          'aws_secret_key': 'secret-of-$name',
        },
      );
      await old.moved(
        {
          'bedrock:work': account('bedrock:work', 'work'),
          'bedrock': account('bedrock', 'home'),
        },
        [old.model('Claude', company: 'bedrock', at: bedrock('eu-west-1'))],
      );
      expect(old.keysAt('bedrock'), [
        'id-of-home:secret-of-home',
        'id-of-work:secret-of-work',
      ]);
    });
  });

  test('a region in capitals is the same region', () async {
    final runtime = await old.moved(
      {
        'bedrock': old.account(
          'bedrock',
          'bedrock-key',
          at: bedrock('EU-WEST-1'),
          more: {'aws_region': 'EU-WEST-1', 'aws_auth_mode': 'bearer'},
        ),
      },
      [old.model('Claude', company: 'bedrock', at: bedrock('EU-WEST-1'))],
    );
    expect(runtime.config.value('providers'), {
      'bedrock': {
        'enabled': true,
        'base_url': bedrock('eu-west-1'),
        'region': 'eu-west-1',
      },
    });
    expect(old.modelsOf(runtime), ['bedrock/claude']);
    expect(
      old.phone.host.secrets.values['provider.bedrock'],
      contains('"host":"bedrock-runtime.eu-west-1.amazonaws.com"'),
    );
  });
}
