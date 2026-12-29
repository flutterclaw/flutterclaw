import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

void main() {
  late FakeHost host;
  late Fixture f;
  setUp(() {
    host = FakeHost();
    f = Fixture.create(
      host: host,
      llm: FakeLlm(providers: knownProviderInfos, catalog: const _Shelves()),
    );
  });

  void moveToChina({bool isThere = true}) => host.status = DeviceStatus(
    deviceName: 'Test phone',
    model: 'Test',
    platform: 'ios',
    osVersion: '1',
    appVersion: '2.0.0',
    timeZone: 'Asia/Shanghai',
    locale: 'zh-Hans-CN',
    isInMainlandChina: isThere,
  );

  List<String> companies() => [for (final view in f.models.providers) view.id];

  Future<List<String>> models(String provider) async => [
    for (final info in await f.models.modelsOf(provider)) info.ref.model,
  ];

  test('everything is offered outside of China', () async {
    expect(companies(), [for (final info in knownProviderInfos) info.id]);
    await f.models.connect('openrouter', apiKey: 'key');
    expect(await models('openrouter'), _Shelves.all);
  });

  group('in mainland China', () {
    test('companies without a license are not offered', () {
      moveToChina();
      expect(companies(), [
        'openrouter',
        'nous',
        'deepseek',
        'groq',
        'mistral',
        'ollama-cloud',
        'ollama',
      ]);
    });

    test('and cannot be connected', () async {
      moveToChina();
      for (final id in ['anthropic', 'openai', 'gemini', 'xai', 'bedrock']) {
        await expectLater(
          f.models.connect(id, apiKey: 'key'),
          refusedWith(RefusalReason.invalidParams),
          reason: id,
        );
      }
      await expectLater(
        f.models.startLogin('chatgpt'),
        refusedWith(RefusalReason.invalidParams),
      );
      expect(await f.models.modelsOf('anthropic'), isEmpty);
      expect(f.host.secrets.values, isEmpty);
    });

    test('their models are left out of what others sell', () async {
      moveToChina();
      await f.models.connect('openrouter', apiKey: 'key');
      expect(await models('openrouter'), ['z-ai/glm-5.3', 'qwen/qwen4']);
      final view = f.models.providers.firstWhere(
        (view) => view.id == 'openrouter',
      );
      expect(view.modelCount, 2);
    });

    test('a model that comes first is one that is offered', () async {
      moveToChina();
      // Groq suggests an open model of OpenAI.
      await f.models.connect('groq', apiKey: 'key');
      expect(f.models.defaultModel, const ModelRef('groq', 'z-ai/glm-5.3'));
    });

    test('a server of the user’s own has what they installed', () async {
      moveToChina();
      await f.models.connect('ollama');
      expect(await models('ollama'), _Shelves.all);
    });

    test('an account that exists goes on working and stays', () async {
      await f.models.connect('anthropic', apiKey: 'key');
      await f.models.connect('openrouter', apiKey: 'key');
      await f.models.setDefault(
        const ModelRef('openrouter', 'openai/gpt-6.2-sol'),
      );
      moveToChina();
      expect(companies(), contains('anthropic'));
      expect(await models('anthropic'), _Shelves.all);
      // A new key can still be typed in.
      await f.models.connect('anthropic', apiKey: 'another');
      // What was chosen does not look as if it were gone.
      expect(await models('openrouter'), [
        'openai/gpt-6.2-sol',
        'z-ai/glm-5.3',
        'qwen/qwen4',
      ]);
    });

    test('a change of the country is announced', () async {
      await f.models.refreshAccounts();
      addTearDown(f.models.close);
      var changes = 0;
      final watching = f.kernel.events.stream.listen((event) {
        if (event case CatalogChanged(catalog: Catalog.models)) changes++;
      });
      addTearDown(watching.cancel);
      moveToChina();
      await f.settle();
      expect(changes, 1);
      // The battery and the like say nothing new about the country.
      moveToChina();
      await f.settle();
      expect(changes, 1);
    });
  });

  test('knows whose models the sellers have', () {
    for (final id in [
      'anthropic/claude-opus-5.5',
      '~openai/gpt-latest',
      'google/gemini-3.8-flash',
      'x-ai/grok-5',
      'gpt-oss:20b',
      'gemma4:31b',
      'claude-sonnet-5-6',
      'openrouter/anthropic.claude',
    ]) {
      expect(isModelNotOfferedInChina(id), isTrue, reason: id);
    }
    for (final id in [
      'z-ai/glm-5.3',
      'deepseek-v4.1-flash',
      'moonshotai/kimi-k3',
      'qwen3-coder:480b',
      'minimax/minimax-m3',
      'meta-llama/llama-4-scout',
      'openrouter/auto',
      'openrouter/free',
      'novita/anything',
      'mistralai/mistral-large-4-0',
      'nousresearch/hermes-4-405b',
    ]) {
      expect(isModelNotOfferedInChina(id), isFalse, reason: id);
    }
  });
}

/// The same models at every provider.
final class _Shelves implements ModelCatalog {
  const _Shelves();

  static const all = [
    'anthropic/claude-opus-5.5',
    'openai/gpt-6.2-sol',
    'z-ai/glm-5.3',
    'qwen/qwen4',
  ];

  @override
  ModelInfo info(ModelRef ref) => const FakeCatalog().info(ref);

  @override
  List<ModelInfo> modelsOf(String provider) => [
    for (final model in all) info(ModelRef(provider, model)),
  ];
}
