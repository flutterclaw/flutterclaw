import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/catalog/migrations.dart';
import 'package:fc_llm/src/catalog/model_snapshot.g.dart';
import 'package:fc_llm/src/catalog/model_table.dart';
import 'package:fc_llm/src/catalog/models_dev.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

/// Data in the shape of models.dev with [count] Groq models.
JsonMap modelsDev({int count = 60, int context = 500000}) => {
  'groq': {
    'models': {
      for (var i = 0; i < count; i++)
        'model-$i': {
          'id': 'model-$i',
          'name': 'Model | $i',
          'tool_call': true,
          'temperature': false,
          'release_date': '2026-01-01',
          'reasoning_options': [
            {
              'type': 'effort',
              'values': ['low', 'high'],
            },
            {'type': 'toggle'},
          ],
          'modalities': {
            'input': ['text', 'image'],
            'output': ['text'],
          },
          'limit': {'context': context, 'output': 1000},
          'cost': {'input': 0.5, 'output': 1.25, 'cache_read': 0.05},
        },
    },
  },
};

void main() {
  group('bundled data', () {
    test('names a model without its maker', () {
      final table = ModelTable(modelSnapshot);
      for (final id in ['openrouter', 'nous']) {
        for (final model in table.of(id).values) {
          expect(model.name ?? '', isNot(contains(': ')), reason: '$id $model');
        }
      }
    });

    test('is small and complete', () {
      expect(utf8.encode(modelSnapshot).length, lessThan(150 * 1024));
      final table = ModelTable(modelSnapshot);
      final rows = modelSnapshot
          .split('\n')
          .where((line) => line.isNotEmpty && !line.startsWith('@'));
      final parsed = [
        for (final provider in table.providers) ...table.of(provider).values,
      ];
      expect(parsed, hasLength(rows.length));
      // What is parsed encodes to the same text.
      expect(parsed.map(encodeModel), rows);
    });

    test('knows the default model of every provider', () {
      final h = Harness(providers: const []);
      addTearDown(h.close);
      for (final info in knownProviderInfos) {
        final model = info.defaultModel;
        if (model == null) continue;
        final found = h.router.catalog.info(ModelRef(info.id, model));
        expect(found.isEstimate, isFalse, reason: '${info.id}/$model');
        expect(found.supportsTools, isTrue);
        expect(
          h.router.catalog.modelsOf(info.id).first.ref,
          ModelRef(info.id, model),
        );
      }
    });

    test('knows every model that replaces another', () {
      final table = ModelTable(modelSnapshot);
      for (final (provider, model) in const [
        ('openai', 'gpt-4o'),
        ('anthropic', 'claude-sonnet-4-5'),
        ('gemini', 'gemini-2.5-flash'),
        ('xai', 'grok-4-1-fast-non-reasoning'),
        ('deepseek', 'deepseek-chat'),
        ('groq', 'llama-3.3-70b-versatile'),
        ('ollama-cloud', 'devstral-2:123b'),
        ('mistral', 'codestral-latest'),
        ('bedrock', 'us.anthropic.claude-sonnet-4-5-20250929-v1:0'),
      ]) {
        final migration = migrationOf(provider, model)!;
        expect(table.of(provider), contains(migration.replacement));
        expect(migrationOf(provider, migration.replacement), isNull);
      }
    });
  });

  test('"Open billing" leads to the page where one pays', () {
    final ollama = knownProviderInfos.firstWhere(
      (info) => info.id == 'ollama-cloud',
    );
    // /settings is the page of the usage.
    expect(ollama.billingUrl, Uri.parse('https://ollama.com/settings/billing'));
    for (final info in knownProviderInfos) {
      expect(info.billingUrl?.scheme ?? 'https', 'https', reason: info.id);
      expect(info.isLocal, info.billingUrl == null, reason: info.id);
    }
  });

  group('lookup', () {
    Harness harness(List<ProviderConfig> providers) {
      final harness = Harness(providers: providers);
      addTearDown(harness.close);
      return harness;
    }

    test('unknown models get a careful estimate', () {
      final catalog = harness([
        providerAt(
          Uri.parse('http://192.168.1.2:11434/v1'),
          id: 'home',
          isLocal: true,
        ),
      ]).router.catalog;
      final unknown = catalog.info(const ModelRef('groq', 'mystery-7b'));
      expect(unknown.isEstimate, isTrue);
      expect(unknown.contextWindow, 128000);
      expect(unknown.price, isNull);
      expect(
        catalog.info(const ModelRef('home', 'mystery-7b')).contextWindow,
        32768,
      );
    });

    test('a model known elsewhere is an estimate without a price', () {
      final info = harness(const []).router.catalog
          .info(const ModelRef('proxy', 'anthropic/claude-sonnet-5.6'));
      expect(info.contextWindow, 1000000);
      expect(info.isEstimate, isTrue);
      expect(info.price, isNull);
    });

    test('regions and variants are the same model', () {
      final catalog = harness(const []).router.catalog;
      for (final id in [
        'us.anthropic.claude-sonnet-5-6',
        'anthropic.claude-sonnet-5-6',
      ]) {
        final info = catalog.info(ModelRef('bedrock', id));
        expect(info.isEstimate, isFalse, reason: id);
        expect(info.ref.model, id);
      }
    });

    test('the window the user set wins', () {
      final catalog = harness([
        providerAt(
          Uri.parse('https://api.groq.com/openai/v1'),
          id: 'groq',
          contextWindow: 9000,
        ),
      ]).router.catalog;
      expect(
        catalog
            .info(const ModelRef('groq', 'openai/gpt-oss-120b'))
            .contextWindow,
        9000,
      );
    });
  });

  group('verify', () {
    late FakeServer server;
    setUp(() async => server = await FakeServer.start());
    tearDown(() => server.close());

    Future<Credential> verify(ProviderConfig provider) {
      final h = Harness(providers: [provider]);
      addTearDown(h.close);
      return h.router.verify(provider, keyFor(provider));
    }

    test('uses the free endpoint where one needs the key', () async {
      server.fallback = (_) => Reply.json(const {
        'data': {'label': 'phone'},
      });
      expect(
        (await verify(providerAt(server.url, id: 'openrouter'))).label,
        'phone',
      );
      expect(server.seen.single.uri.path, '/v1/key');
      server.fallback = (_) => Reply.json(const {'data': <Object>[]});
      final checked = await verify(providerAt(server.url, id: 'openai'));
      expect(checked.label, '…0001');
      expect(server.seen.last.uri.path, '/v1/models');
    });

    test('learns whether the account has ever bought credit', () async {
      final provider = providerAt(server.url, id: 'openrouter');
      for (final (said, hasCredit) in [(true, false), (false, true)]) {
        server.fallback = (_) => Reply.json({
          'data': {'label': 'phone', 'is_free_tier': said},
        });
        expect((await verify(provider)).hasCredit, hasCredit);
      }
      // It did not say, or said something else than yes or no.
      for (final data in const [
        {'label': 'phone'},
        {'label': 'phone', 'is_free_tier': 'no'},
        null,
      ]) {
        server.fallback = (_) => Reply.json({'data': data});
        expect((await verify(provider)).hasCredit, isNull);
      }
      server.fallback = (_) => Reply.json(const {'data': <Object>[]});
      expect(
        (await verify(providerAt(server.url, id: 'openai'))).hasCredit,
        isNull,
      );
    });

    test('asks for one short answer where lists are public', () async {
      server.fallback = (_) => Reply.sse(chatAnswer('Hi', finish: 'length'));
      final checked = await verify(providerAt(server.url, id: 'nous'));
      expect(checked.hasCredit, isTrue);
      final request = server.seen.single;
      expect(request.uri.path, '/v1/chat/completions');
      expect(request.json['max_tokens'], 16);
    });

    test('a refused key fails, an empty account does not', () async {
      final provider = providerAt(server.url, id: 'nous');
      server.fallback = (_) =>
          Reply.json(const {'error': 'Invalid key'}, status: 401);
      await expectLater(
        verify(provider),
        throwsA(
          isA<LlmException>().having((e) => e.failure, 'x', LlmFailure.auth),
        ),
      );
      server.fallback = (_) =>
          Reply.json(const {'error': 'Insufficient credits'}, status: 402);
      final checked = await verify(provider);
      expect(checked.id, 'main');
      expect(checked.hasCredit, isFalse);
      expect(server.seen, hasLength(2));
      server.fallback = (_) =>
          Reply.json(const {'error': 'Too many requests'}, status: 429);
      expect((await verify(provider)).hasCredit, isNull);
    });

    test('a server at home need not list its models', () async {
      server.fallback = (_) => const Reply(status: 404);
      final provider = providerAt(server.url, isCustom: true);
      expect((await verify(provider)).id, 'main');
    });
  });

  group('check', () {
    late FakeServer server;
    setUp(() async => server = await FakeServer.start());
    tearDown(() => server.close());

    Harness harness(ProviderConfig provider, List<String> keys) {
      final h = Harness(
        providers: [provider],
        credentials: [
          for (final key in keys) keyFor(provider, id: key, secret: key),
        ],
      );
      addTearDown(h.close);
      return h;
    }

    Reply answer(int status) => status == 200
        ? Reply.sse(chatAnswer('Hi', finish: 'length'))
        : Reply.json(const {'error': 'No'}, status: status);

    Matcher failsWith(LlmFailure failure) => throwsA(
      isA<LlmException>().having((e) => e.failure, 'failure', failure),
    );

    test('one key that works is enough', () async {
      server.fallback = (request) =>
          request.headers['authorization']!.contains('old')
          ? answer(401)
          : Reply.json(const {'data': <Object>[]});
      final provider = providerAt(server.url, id: 'openai');
      final h = harness(provider, ['old', 'new']);
      await h.router.check(provider);
      expect(server.seen, hasLength(2));
      await expectLater(
        harness(provider, ['old']).router.check(provider),
        failsWith(LlmFailure.auth),
      );
    });

    test('is remembered, unless the settings are only tried', () async {
      server.fallback = (_) => answer(401);
      final provider = providerAt(server.url, id: 'nous');
      final h = harness(provider, ['key']);
      await expectLater(
        h.router.check(provider, isTrial: true),
        failsWith(LlmFailure.auth),
      );
      expect(h.router.problemOf('nous'), isNull);
      await expectLater(h.router.check(provider), failsWith(LlmFailure.auth));
      expect(h.router.problemOf('nous')!.needsSignIn, isTrue);
      server.fallback = (_) => answer(200);
      await h.router.check(provider);
      expect(h.router.problemOf('nous'), isNull);
    });

    test('an unpaid bill counts, and only an answer settles it', () async {
      server.fallback = (request) => request.method == 'GET'
          ? Reply.json(const {'data': <Object>[]})
          : answer(402);
      final nous = providerAt(server.url, id: 'nous');
      await harness(nous, ['key']).router.check(nous, isTrial: true);
      await expectLater(
        harness(nous, ['key']).router.check(nous),
        failsWith(LlmFailure.billing),
      );

      final openAi = providerAt(server.url, id: 'openai');
      final h = harness(openAi, ['key']);
      await h.run(ask(const [ModelRef('openai', 'gpt')]));
      expect(h.router.problemOf('openai')!.needsSignIn, isFalse);
      await h.router.check(openAi);
      expect(h.router.problemOf('openai')!.needsSignIn, isFalse);
    });

    test('a server that is away says nothing about the key', () async {
      final provider = providerAt(server.url, id: 'openai');
      final h = harness(provider, ['key']);
      server.fallback = (_) => answer(503);
      await expectLater(h.router.check(provider), throwsA(isA<LlmException>()));
      expect(h.router.problemOf('openai'), isNull);
    });
  });

  group('refresh', () {
    late FakeServer server;
    late Directory directory;
    setUp(() async {
      server = await FakeServer.start();
      directory = Directory.systemTemp.createTempSync('fc_llm_');
    });
    tearDown(() async {
      await server.close();
      directory.deleteSync(recursive: true);
    });

    Harness start({TestEnvironment? environment, DateTime? now}) {
      final h = Harness(
        providers: const [],
        cacheDirectory: directory.path,
        environment: environment,
        now: now,
        modelsUrl: '${server.origin}/api.json',
      );
      addTearDown(h.close);
      return h;
    }

    int window(Harness h) =>
        h.router.catalog.info(const ModelRef('groq', 'model-1')).contextWindow;

    test('downloads once a day and only what changed', () async {
      server.replies.addAll([
        Reply.json(modelsDev(), headers: {'etag': '"v1"'}),
        const Reply(status: 304),
      ]);
      final h = start();
      await Future.wait([h.router.refreshCatalog(), h.router.refreshCatalog()]);
      await h.router.refreshCatalog();
      expect(server.seen, hasLength(1));
      expect(window(h), 500000);
      final info = h.router.catalog.info(const ModelRef('groq', 'model-1'));
      expect(info.name, 'Model   1');
      expect(info.efforts, [
        ReasoningEffort.none,
        ReasoningEffort.low,
        ReasoningEffort.high,
      ]);

      // The next start of the app reads the file.
      final later = start(now: h.clock.now().add(const Duration(hours: 25)));
      await later.router.refreshCatalog();
      expect(server.seen, hasLength(2));
      expect(server.seen.last.headers['if-none-match'], '"v1"');
      expect(window(later), 500000);
      final third = start(now: later.clock.now().add(const Duration(hours: 1)));
      await third.router.refreshCatalog();
      expect(server.seen, hasLength(2));
      expect(window(third), 500000);
      expect(directory.listSync(), hasLength(1));
    });

    test('damaged data never replaces good data', () async {
      server.replies.addAll([
        Reply.json(modelsDev()),
        Reply.sse('{"groq": {"mod'),
        Reply.json(modelsDev(count: 2, context: 9000)),
        const Reply(status: 500),
      ]);
      final h = start();
      await h.router.refreshCatalog();
      for (var i = 0; i < 3; i++) {
        h.clock.advance(const Duration(days: 2));
        await h.router.refreshCatalog();
        expect(window(h), 500000);
      }
      expect(server.seen, hasLength(4));
      // After a failure it waits before it asks again.
      h.clock.advance(const Duration(minutes: 1));
      await h.router.refreshCatalog();
      expect(server.seen, hasLength(4));
      final next = start();
      await next.router.refreshCatalog();
      expect(window(next), 500000);
    });

    test(
      'data kept by an older app gives way to what the app brings',
      () async {
        server.replies.add(Reply.json(modelsDev()));
        await start().router.refreshCatalog();
        final file = directory.listSync().single as File;
        final lines = file.readAsLinesSync();
        lines[0] = jsonEncode({
          ...tryDecodeJsonObject(lines[0])!,
          'bundle': 'of-another-release',
        });
        file.writeAsStringSync(lines.join('\n'));

        final h = start(environment: TestEnvironment(isMetered: true));
        await h.router.refreshCatalog();
        expect(window(h), 128000);
      },
    );

    test('a clock that ran ahead does not stop it for good', () async {
      server.replies.addAll([
        Reply.json(modelsDev()),
        Reply.json(modelsDev(context: 9000)),
      ]);
      await start(now: DateTime.utc(2030)).router.refreshCatalog();
      final h = start();
      await h.router.refreshCatalog();
      expect(server.seen, hasLength(2));
      expect(window(h), 9000);
    });

    test('does not use a metered or missing connection', () async {
      for (final environment in [
        TestEnvironment(isMetered: true),
        TestEnvironment(isOnline: false),
      ]) {
        await start(environment: environment).router.refreshCatalog();
      }
      expect(server.seen, isEmpty);
    });
  });

  test('models.dev: Bedrock lists each model once', () {
    JsonMap entry(String id) => {
      'id': id,
      'tool_call': true,
      'modalities': {
        'output': ['text'],
      },
      'limit': {'context': 200000},
    };
    final models = readModelsDev({
      'amazon-bedrock': {
        'models': {
          for (final id in [
            'global.a.x',
            'us.a.x',
            'a.x',
            'a.only-bare',
            'eu.a.only-bare',
          ])
            id: entry(id),
        },
      },
    })['bedrock']!;
    expect(models.map((m) => m.ref.model), ['a.only-bare', 'global.a.x']);
  });
}
