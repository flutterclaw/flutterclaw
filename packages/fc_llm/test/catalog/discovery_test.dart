import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/harness.dart';

void main() {
  late FakeServer server;
  setUp(() async => server = await FakeServer.start());
  tearDown(() => server.close());

  Future<(Harness, List<ModelInfo>)> discover(ProviderConfig provider) async {
    final h = Harness(providers: [provider]);
    addTearDown(h.close);
    return (h, await h.router.discoverModels(provider));
  }

  test('reads the rich list of OpenRouter', () async {
    server.replies.add(
      Reply.json({
        'data': [
          {
            'id': 'lab/new',
            'name': 'Lab: New',
            'context_length': 300000,
            'architecture': {
              'input_modalities': ['text', 'image', 'file'],
              'output_modalities': ['text'],
            },
            'top_provider': {'max_completion_tokens': 9000},
            'supported_parameters': ['tools', 'reasoning'],
            'reasoning': {
              'supported_efforts': ['high', 'low'],
            },
            'pricing': {'prompt': '0.000002', 'completion': '0.00001'},
          },
          {
            'id': 'lab/no-tools',
            'context_length': 1000,
            'supported_parameters': ['temperature'],
          },
          {'id': 'openai/text-embedding-9', 'context_length': 8000},
          {'id': 'z-ai/glm-5.3', 'context_length': 1048576},
        ],
      }),
    );
    final provider = providerAt(server.url, id: 'openrouter');
    final (h, models) = await discover(provider);
    // The recommended model first, and only models that can use tools.
    expect(models.map((m) => m.ref.model), ['z-ai/glm-5.3', 'lab/new']);
    final model = models.last;
    // The list groups them by maker, so the name need not repeat it.
    expect(model.name, 'New');
    expect(model.contextWindow, 300000);
    expect(model.maxOutput, 9000);
    expect(model.inputs, {'text', 'image', 'pdf'});
    expect(model.supportsTemperature, isFalse);
    expect(model.efforts, [
      ReasoningEffort.none,
      ReasoningEffort.low,
      ReasoningEffort.high,
    ]);
    expect(model.price!.input, closeTo(2, 1e-9));
    expect(h.router.catalog.info(model.ref).contextWindow, 300000);
    expect(server.seen.single.uri.path, '/v1/models');
  });

  test('how hard a model thinks by itself is kept over a restart', () async {
    server.replies.add(
      Reply.json({
        'data': [
          for (final (id, own, isOn) in [
            ('a/deep', 'xhigh', true),
            ('a/light', 'low', true),
            ('a/silent', 'high', false),
          ])
            {
              'id': id,
              'context_length': 100000,
              'supported_parameters': ['tools', 'reasoning'],
              'reasoning': {
                'mandatory': false,
                'default_enabled': isOn,
                'default_effort': own,
                'supported_efforts': ['xhigh', 'high', 'medium', 'low'],
              },
            },
        ],
      }),
    );
    final provider = providerAt(server.url, id: 'openrouter');
    final directory = Directory.systemTemp.createTempSync('listed_models');
    addTearDown(() => directory.deleteSync(recursive: true));
    Harness start() {
      final h = Harness(providers: [provider], cacheDirectory: directory.path);
      addTearDown(h.close);
      return h;
    }

    await start().router.discoverModels(provider);
    final catalog = start().router.catalog;
    expect(
      [
        for (final name in const ['deep', 'light', 'silent', 'unknown'])
          catalog.info(ModelRef('openrouter', 'a/$name')).defaultEffort,
      ],
      [ReasoningEffort.xhigh, ReasoningEffort.low, ReasoningEffort.none, null],
    );
    // The catalog stays what it was.
    expect(catalog.modelsOf('openrouter').length, greaterThan(50));
  });

  test('reads the list of Google', () async {
    server.replies.add(
      Reply.json({
        'models': [
          {
            'name': 'models/gemini-3.8-flash',
            'displayName': 'Gemini 3.8 Flash',
            'inputTokenLimit': 1048576,
            'outputTokenLimit': 65536,
            'supportedGenerationMethods': ['generateContent'],
          },
          {
            'name': 'models/embedding-1',
            'supportedGenerationMethods': ['embedContent'],
          },
        ],
      }),
    );
    final (_, models) = await discover(
      providerAt(server.url, id: 'gemini', wire: WireFormat.gemini),
    );
    expect(models.single.ref.model, 'gemini-3.8-flash');
    expect(models.single.efforts, isNotEmpty);
  });

  test('asks Ollama how much it really loads', () async {
    server.fallback = (request) => request.uri.path == '/api/ps'
        // Added to Ollama later than the others.
        ? const Reply(status: 404)
        : request.uri.path == '/api/version'
        ? Reply.json({'version': '0.9.0'})
        : request.uri.path == '/v1/models'
        ? Reply.json({'object': 'list', 'data': null})
        : request.uri.path == '/api/tags'
        ? Reply.json({
            'models': [
              {'name': 'qwen3:8b'},
              {'name': 'gemma:2b'},
            ],
          })
        : Reply.json({
            'capabilities': [
              'completion',
              if (request.json['model'] == 'qwen3:8b') 'tools',
            ],
            'parameters': 'stop "x"\nnum_ctx    16384',
            'model_info': {'qwen3.context_length': 40960},
          });
    final (_, models) = await discover(
      providerAt(server.url, id: 'ollama', isLocal: true),
    );
    expect(models.single.ref.model, 'qwen3:8b');
    expect(models.single.contextWindow, 16384);
  });

  test('says when the address is not that of an API', () async {
    server.replies.add(Reply.sse('<html>Welcome</html>'));
    final provider = providerAt(server.url);
    await expectLater(
      discover(provider),
      throwsA(
        isA<LlmException>().having(
          (e) => e.message,
          'message',
          contains('base URL'),
        ),
      ),
    );
  });

  group('Ollama', () {
    /// Answers as Ollama does. [show] gives the details of a model.
    void play(
      List<String> names, {
      required Reply Function(String name) show,
      List<JsonMap> running = const [],
    }) {
      server.fallback = (request) => switch (request.uri.path) {
        '/v1/models' => Reply.json({
          'data': [
            for (final name in names) {'id': name},
          ],
        }),
        '/api/version' => Reply.json({'version': '0.9.0'}),
        '/api/tags' => Reply.json({
          'models': [
            for (final name in names) {'name': name},
          ],
        }),
        '/api/ps' => Reply.json({'models': running}),
        '/api/show' => show(request.json['model']! as String),
        _ => const Reply(status: 404),
      };
    }

    Reply details({int trained = 131072}) => Reply.json({
      'capabilities': ['completion', 'tools'],
      'model_info': {'llama.context_length': trained},
    });

    ProviderConfig provider() =>
        providerAt(server.url, id: 'ollama', isLocal: true);

    test('tells how hard each model can think', () async {
      final shown = <String, JsonMap>{
        'plain': {
          'capabilities': ['completion', 'tools'],
        },
        'new': {
          'capabilities': ['completion', 'tools', 'thinking'],
          'thinking': {
            'values': [false, 'low', 'max', 'deep'],
            'default': 'max',
          },
        },
        'switch': {
          'capabilities': ['completion', 'tools', 'thinking'],
          'thinking': {
            'values': [true, false],
            'default': true,
          },
        },
        'old': {
          'capabilities': ['completion', 'tools', 'thinking'],
        },
        'gpt-oss:20b': {
          'capabilities': ['completion', 'tools', 'thinking'],
        },
      };
      play([...shown.keys], show: (name) => Reply.json(shown[name]!));
      final (_, models) = await discover(provider());
      expect(
        {
          for (final model in models)
            model.ref.model: [for (final e in model.efforts) e.name],
        },
        {
          'plain': <String>[],
          'new': ['none', 'low', 'max'],
          'switch': ['none', 'high'],
          'old': ['none', 'low', 'medium', 'high'],
          'gpt-oss:20b': ['low', 'medium', 'high'],
        },
      );
      expect(
        [for (final model in models) ?model.defaultEffort],
        [ReasoningEffort.max],
      );
    });

    test('what a model was trained for is not what is loaded', () async {
      play(
        ['gpt-oss:20b', 'tiny:1b', 'llama3.1:8b'],
        show: (name) => details(trained: name == 'tiny:1b' ? 8192 : 131072),
        running: const [
          {'model': 'llama3.1:8b', 'context_length': 65536},
        ],
      );
      final (_, models) = await discover(provider());
      expect(
        {for (final model in models) model.ref.model: model.contextWindow},
        {'gpt-oss:20b': 32768, 'tiny:1b': 8192, 'llama3.1:8b': 65536},
      );
      expect(models.first.isEstimate, isTrue);
      expect(models.last.isEstimate, isFalse);
    });

    test('one damaged model does not hide the others', () async {
      play(
        ['broken:1b', 'qwen3:8b'],
        show: (name) => name == 'broken:1b'
            ? Reply.json(const {'error': 'invalid manifest'}, status: 500)
            : details(),
      );
      final (_, models) = await discover(provider());
      expect(models.map((m) => m.ref.model), contains('qwen3:8b'));
    });
  });

  group('an own server that was added by its address', () {
    ProviderConfig provider([String path = '/v1']) => providerAt(
      server.url.replace(path: path),
      id: 'den',
      isCustom: true,
      isLocal: true,
    );

    /// Answers [replies] by path, and like LM Studio to everything else.
    void play(Map<String, JsonMap> replies) => server.fallback = (request) =>
        Reply.json(
          replies[request.uri.path] ?? const {'error': 'Unexpected endpoint'},
        );

    const list = {
      'data': [
        {'id': 'qwen3:8b'},
        {'id': 'den/other'},
      ],
    };

    test('is recognized as Ollama, also behind a path', () async {
      play({
        '/box/v1/models': list,
        '/box/api/version': {'version': '0.9.0'},
        '/box/api/tags': {
          'models': [
            {'name': 'qwen3:8b'},
          ],
        },
        '/box/api/show': {
          'capabilities': ['completion', 'tools', 'vision'],
          'parameters': 'num_ctx 65536',
        },
      });
      final (_, models) = await discover(provider('/box/v1'));
      expect(models.single.contextWindow, 65536);
      expect(models.single.isEstimate, isFalse);
      expect(models.single.inputs, {'text', 'image'});
    });

    test('is recognized as LM Studio', () async {
      play({
        '/v1/models': list,
        '/api/v1/models': {
          'models': [
            {
              'type': 'llm',
              'key': 'qwen3:8b',
              'loaded_instances': [
                {
                  'config': {'context_length': 12000},
                },
              ],
              'max_context_length': 131072,
              'capabilities': {
                'vision': true,
                'trained_for_tool_use': true,
                'reasoning': {
                  'allowed_options': ['off', 'on'],
                  'default': 'on',
                },
              },
            },
            {
              'type': 'llm',
              'key': 'den/other',
              'loaded_instances': <Object?>[],
              'max_context_length': 131072,
            },
          ],
        },
      });
      final (_, models) = await discover(provider());
      final [loaded, other] = models;
      expect(loaded.contextWindow, 12000);
      expect(loaded.efforts, [ReasoningEffort.none, ReasoningEffort.high]);
      expect(loaded.inputs, {'text', 'image'});
      expect(other.isEstimate, isTrue);
      expect(other.contextWindow, 32768);
      expect(other.inputs, {'text'});
    });

    test('is recognized as an older LM Studio', () async {
      play({
        '/v1/models': list,
        '/api/v0/models': {
          'data': [
            {
              'id': 'qwen3:8b',
              'type': 'vlm',
              'max_context_length': 131072,
              'loaded_context_length': 9000,
            },
            {
              'id': 'den/other',
              'type': 'embeddings',
              'max_context_length': 512,
            },
          ],
        },
      });
      final (_, models) = await discover(provider());
      expect(models.single.contextWindow, 9000);
      expect(models.single.inputs, {'text', 'image'});
    });

    test('is recognized as llama.cpp', () async {
      play({
        '/v1/models': {
          'data': [
            {
              'id': 'some.gguf',
              'meta': {'n_ctx_train': 131072},
            },
          ],
        },
        '/props': {
          'default_generation_settings': {'n_ctx': 10240},
          'modalities': {'vision': true},
        },
      });
      final (_, models) = await discover(provider());
      expect(models.single.contextWindow, 10240);
      expect(models.single.inputs, {'text', 'image'});
    });

    test('is used as it is when it is something else', () async {
      server.fallback = (request) => request.uri.path == '/v1/models'
          ? Reply.json(list)
          : const Reply(status: 404);
      final (_, models) = await discover(provider());
      expect(models, hasLength(2));
      expect(models.every((model) => model.isEstimate), isTrue);
    });

    test(
      'is still known after a restart, but not at another address',
      () async {
        play({
          '/v1/models': list,
          '/api/v0/models': {
            'data': [
              {
                'id': 'qwen3:8b',
                'type': 'vlm',
                'max_context_length': 131072,
                'loaded_context_length': 9000,
              },
            ],
          },
        });
        final directory = Directory.systemTemp.createTempSync('own_models');
        addTearDown(() => directory.deleteSync(recursive: true));
        Harness start(ProviderConfig provider) {
          final h = Harness(
            providers: [provider],
            cacheDirectory: directory.path,
          );
          addTearDown(h.close);
          return h;
        }

        final here = provider();
        await start(here).router.discoverModels(here);
        server.fallback = (_) => const Reply(status: 500);

        final catalog = start(here).router.catalog;
        expect(catalog.modelsOf('den'), hasLength(2));
        final known = catalog.info(const ModelRef('den', 'qwen3:8b'));
        expect(known.contextWindow, 9000);
        expect(known.inputs, {'text', 'image'});
        expect(known.isEstimate, isFalse);
        expect(
          catalog.info(const ModelRef('den', 'den/other')).isEstimate,
          isTrue,
        );

        final moved = providerAt(
          Uri.parse('http://192.168.1.9:1234/v1'),
          id: 'den',
          isCustom: true,
          isLocal: true,
        );
        expect(start(moved).router.catalog.modelsOf('den'), isEmpty);
        // Nor at another path of the same computer.
        expect(
          start(provider('/typo')).router.catalog.modelsOf('den'),
          isEmpty,
        );
      },
    );
  });

  group('models for pictures and recordings of an own server', () {
    ProviderConfig den() => providerAt(server.url, id: 'den', isCustom: true);

    List<String> named(Harness h, MediaTask task) => [
      for (final model in h.router.mediaModels('den', task)) model.ref.model,
    ];

    void lists(List<JsonMap> entries) => server.fallback = (request) =>
        request.uri.path == '/v1/models'
        ? Reply.json({'data': entries})
        : const Reply(status: 404);

    test('are known by their names, and do not chat', () async {
      lists([
        for (final id in const [
          'gpt-5.5',
          'dall-e-2',
          'openai/dall-e-3',
          'gpt-image-1',
          'black-forest-labs/FLUX.1-schnell',
          'whisper-large-v3',
          'gpt-4o-transcribe',
          'parakeet-tdt-0.6b',
          'gpt-4o-mini-tts',
          // These only look at pictures, or work on them.
          'qwen3-vl-8b',
          'llama-3.2-vision',
          'flux-prompt-writer',
          'stable-diffusion-inpainting',
          'fluxion-7b',
        ])
          {'id': id},
      ]);
      final (h, models) = await discover(den());
      expect(named(h, MediaTask.makeImages), [
        'openai/dall-e-3',
        'gpt-image-1',
        'black-forest-labs/FLUX.1-schnell',
        'dall-e-2',
      ]);
      expect(named(h, MediaTask.transcribe), [
        'whisper-large-v3',
        'gpt-4o-transcribe',
        'parakeet-tdt-0.6b',
      ]);
      final chats = {for (final model in models) model.ref.model};
      expect(chats, containsAll(['gpt-5.5', 'qwen3-vl-8b', 'fluxion-7b']));
      expect(
        chats.intersection({
          ...named(h, MediaTask.makeImages),
          ...named(h, MediaTask.transcribe),
        }),
        isEmpty,
      );
    });

    test('are what the server says they are, whatever the name', () async {
      lists([
        {'id': 'my-painter', 'type': 'image'},
        {'id': 'my-ears', 'type': 'transcribe'},
        {'id': 'flux-chat', 'type': 'chat'},
        {
          'id': 'banana',
          'supported_endpoint_types': ['image-generation', 'openai'],
        },
        {
          'id': 'easel',
          'architecture': {
            'input_modalities': ['text'],
            'output_modalities': ['image'],
          },
        },
        {
          'id': 'sdxl-describer',
          'architecture': {
            'input_modalities': ['image', 'text'],
            'output_modalities': ['text'],
          },
        },
      ]);
      final (h, models) = await discover(den());
      expect(named(h, MediaTask.makeImages), ['my-painter', 'banana', 'easel']);
      expect(named(h, MediaTask.transcribe), ['my-ears']);
      expect(
        {for (final model in models) model.ref.model},
        {'flux-chat', 'banana', 'sdxl-describer'},
      );
    });

    test('are still known after a restart, without a request', () async {
      lists([
        {'id': 'flux-dev'},
        {'id': 'whisper-1'},
      ]);
      final directory = Directory.systemTemp.createTempSync('own_media');
      addTearDown(() => directory.deleteSync(recursive: true));
      Harness start() {
        final h = Harness(providers: [den()], cacheDirectory: directory.path);
        addTearDown(h.close);
        return h;
      }

      await start().router.discoverModels(den());
      final asked = server.seen.length;
      final h = start();
      expect(named(h, MediaTask.makeImages), ['flux-dev']);
      expect(named(h, MediaTask.transcribe), ['whisper-1']);
      expect(h.router.catalog.modelsOf('den'), isEmpty);
      expect(server.seen, hasLength(asked));
    });
  });

  test('a server at home loads less than a data center', () {
    final h = Harness(
      providers: [
        providerAt(server.url, id: 'home', isCustom: true, isLocal: true),
      ],
    );
    addTearDown(h.close);
    final info = h.router.catalog.info(
      const ModelRef('home', 'openai/gpt-oss-120b'),
    );
    expect(info.isEstimate, isTrue);
    expect(info.contextWindow, 32768);
    expect(info.efforts, isNotEmpty);
  });

  test('an empty or foreign list does not empty the catalog', () async {
    final provider = providerAt(server.url, id: 'groq');
    final h = Harness(providers: [provider]);
    addTearDown(h.close);
    final before = h.router.catalog.modelsOf('groq');
    expect(before, isNotEmpty);

    server.replies.add(Reply.json(const {'data': <Object>[]}));
    expect(await h.router.discoverModels(provider), hasLength(before.length));
    server.replies.add(Reply.json(const {'message': 'Welcome'}));
    await expectLater(
      h.router.discoverModels(provider),
      throwsA(isA<LlmException>()),
    );
    expect(h.router.catalog.modelsOf('groq'), hasLength(before.length));
  });
}
