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
            'name': 'New',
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
