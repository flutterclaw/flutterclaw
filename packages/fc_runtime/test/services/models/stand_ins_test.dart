import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

const _chosen = ModelRef('anvil', 'anvil-pro');

/// What the companies have. The price tells how able a model is.
const _prices = {
  'anvil/anvil-pro': 6.0,
  'brook/brook-pro': 5.0,
  'brook/brook-nano': 0.2,
  'brook/brook-contributor': 0.0,
  'cedar/cedar-mini': 0.3,
  'dune/qwen': 1.0,
  'elm/elm-mini': 0.1,
};

final class _Catalog implements ModelCatalog {
  const _Catalog();

  @override
  ModelInfo info(ModelRef ref) => ModelInfo(
    ref: ref,
    contextWindow: switch (ref.provider) {
      'cedar' => 32000,
      'elm' => 4000,
      _ => 200000,
    },
    inputs: const {'text', 'image'},
    price: switch (_prices['$ref']) {
      final price? => ModelPrice(input: price, output: price),
      null => null,
    },
    isEstimate: !_prices.containsKey('$ref'),
  );

  @override
  List<ModelInfo> modelsOf(String provider) => [
    for (final id in _prices.keys)
      if (ModelRef.tryParse(id) case final ref? when ref.provider == provider)
        info(ref),
  ];
}

ProviderInfo _company(String id, String model) => ProviderInfo(
  id: id,
  name: id,
  baseUrl: Uri.parse('https://$id.test/v1'),
  wire: WireFormat.openAiChat,
  auth: const [AuthMethod.apiKey],
  defaultModel: model,
);

void main() {
  late Fixture f;
  late FakeHost host;

  setUp(() async {
    host = FakeHost();
    f = Fixture.create(
      host: host,
      llm: FakeLlm(
        catalog: const _Catalog(),
        providers: [
          _company('anvil', 'anvil-pro'),
          _company('cedar', 'cedar-mini'),
          _company('brook', 'brook-pro'),
          _company('elm', 'elm-mini'),
          _company('dune', 'openai/gpt-oss-120b'),
        ],
      ),
    );
    await f.models.connect('anvil', apiKey: 'a');
  });

  List<String> standIns({int tokens = 0}) => [
    for (final ref in f.models.standInsOf(
      f.agents.defaultAgent,
      _chosen,
      tokens: tokens,
    ))
      '$ref',
  ];

  Future<void> connectAll() async {
    await f.models.connect(
      'home',
      baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
    );
    await f.models.connect('cedar', apiKey: 'c');
    await f.models.connect('brook', apiKey: 'b');
  }

  test('without a decision the other accounts take over', () async {
    expect(f.models.defaultFallbacks, isNull);
    expect(standIns(), isEmpty);
    await connectAll();
    f.kernel.store.usage.add(
      day: '2027-01-01',
      agentId: 'default',
      model: const ModelRef('home', 'llama'),
      source: 'app',
      usage: const LlmUsage(calls: 1),
    );
    expect(standIns(), ['brook/brook-pro', 'cedar/cedar-mini', 'home/llama']);
  });

  test('in mainland China with a model that is offered there', () async {
    await f.models.connect('dune', apiKey: 'd');
    expect(standIns(), ['dune/openai/gpt-oss-120b']);
    host.status = const DeviceStatus(
      deviceName: 'Test phone',
      model: 'Test',
      platform: 'ios',
      osVersion: '1',
      appVersion: '2.0.0',
      timeZone: 'Asia/Shanghai',
      locale: 'zh-Hans-CN',
      isInMainlandChina: true,
    );
    expect(standIns(), ['dune/qwen']);
  });

  test('a conversation too long for a model is not cut for it', () async {
    await connectAll();
    expect(standIns(tokens: 100000), ['brook/brook-pro']);
  });

  test('nothing leaves the phone for its own model by itself', () async {
    await connectAll();
    expect(
      f.models.standInsOf(
        f.agents.defaultAgent,
        const ModelRef(phoneProviderId, 'gemini-nano'),
      ),
      isEmpty,
    );
    // Whoever says so gets it.
    await f.models.setFallbacks(const [ModelRef('cedar', 'cedar-mini')]);
    expect(
      f.models.standInsOf(
        f.agents.defaultAgent,
        const ModelRef(phoneProviderId, 'gemini-nano'),
      ),
      const [ModelRef('cedar', 'cedar-mini')],
    );
  });

  test('a model with a small window does not step in by itself', () async {
    await connectAll();
    await f.models.connect('elm', apiKey: 'e');
    expect(standIns(), isNot(contains('elm/elm-mini')));
    expect(standIns(), contains('cedar/cedar-mini'));
  });

  test('each account answers with what was used last', () async {
    await connectAll();
    void use(String day, String model, {int calls = 1}) =>
        f.kernel.store.usage.add(
          day: day,
          agentId: 'default',
          model: ModelRef.tryParse(model)!,
          source: 'app',
          usage: LlmUsage(calls: calls),
        );
    use('2027-01-01', 'brook/brook-pro', calls: 90);
    use('2027-01-02', 'brook/brook-nano');
    expect(standIns(), contains('brook/brook-nano'));
    // The one for titles is not one the user talks with.
    await f.config.patch({
      'auxiliary': {'model': 'brook/brook-nano'},
    });
    expect(standIns(), contains('brook/brook-pro'));
  });

  test('a model that trains on chats never takes over by itself', () async {
    await connectAll();
    f.kernel.store.usage.add(
      day: '2027-01-02',
      agentId: 'default',
      model: const ModelRef('brook', 'brook-contributor'),
      source: 'app',
      usage: const LlmUsage(calls: 1),
    );
    expect(standIns(), contains('brook/brook-pro'));
    expect(standIns(), isNot(contains('brook/brook-contributor')));
  });

  test('an empty list means never, and a list means only that', () async {
    await connectAll();
    await f.models.setFallbacks(const []);
    expect(f.models.defaultFallbacks, isEmpty);
    expect(standIns(), isEmpty);
    await f.models.setFallbacks(const [ModelRef('cedar', 'cedar-mini')]);
    expect(standIns(), ['cedar/cedar-mini']);
    await f.models.setFallbacks(null);
    expect(standIns(), hasLength(2));
  });

  test('an agent decides for itself, and that is kept', () async {
    await connectAll();
    await f.agents.save(f.agents.defaultAgent.copyWith(fallbacks: const []));
    await f.restart();
    expect(f.agents.defaultAgent.fallbacks, isEmpty);
    expect(standIns(), isEmpty);
    await f.agents.save(f.agents.defaultAgent.copyWith(fallbacks: null));
    await f.restart();
    expect(f.agents.defaultAgent.fallbacks, isNull);
  });

  test('without the only model of a list, nothing is decided', () async {
    await connectAll();
    await f.models.setFallbacks(const [ModelRef('cedar', 'cedar-mini')]);
    await f.models.disconnect('cedar');
    expect(f.models.defaultFallbacks, isNull);
    expect(standIns(), contains('brook/brook-pro'));
  });
}
