import 'package:fc_runtime/src/store/message_store.dart';

import 'support/engine.dart';

const _friend = Principal(id: 'telegram:7', surface: Surface.directMessage);
const _cheap = ModelRef('fake', 'cheap');
const _blind = ModelRef('fake', 'blind');
const _home = ModelRef('home', 'llama');

/// Known prices, and one model that sees nothing.
final class _Prices implements ModelCatalog {
  const _Prices();

  @override
  List<ModelInfo> modelsOf(String provider) => const [];

  @override
  ModelInfo info(ModelRef ref) => ModelInfo(
    ref: ref,
    name: ref.model,
    contextWindow: 128000,
    inputs: ref == _blind ? const {'text'} : const {'text', 'image'},
    price: switch (ref) {
      _blind => const ModelPrice(input: 0.01, output: 0.01),
      _cheap => const ModelPrice(input: 0.1, output: 0.2),
      _home => null,
      _ when ref.model.endsWith('-contributor') => const ModelPrice(
        input: 0,
        output: 0,
      ),
      _ => const ModelPrice(input: 1, output: 2),
    },
  );
}

/// The server at home has a model as small as that of a phone.
final class _SmallHome implements ModelCatalog {
  const _SmallHome();

  @override
  List<ModelInfo> modelsOf(String provider) => const [];

  @override
  ModelInfo info(ModelRef ref) =>
      ModelInfo(ref: ref, contextWindow: ref == _home ? 4096 : 128000);
}

ProviderView _provider(String id, {bool isLocal = false}) => ProviderView(
  id: id,
  name: id,
  baseUrl: Uri.parse('https://$id.example'),
  auth: const {ProviderAuth.apiKey},
  isConfigured: true,
  isLocal: isLocal,
);

/// The first [failing] models of the request do not answer, the next one does.
ScriptedReply _handedOver(int failing) => (request) async* {
  final models = request.models;
  yield LlmStarted(models.first);
  for (var i = 0; i < failing; i++) {
    yield LlmModelChanged(
      from: models[i],
      to: models[i + 1],
      error: const LlmException(LlmFailure.overloaded, 'Scripted'),
    );
  }
  yield LlmCompleted(
    message: LlmMessage.assistant('Hi.'),
    finish: LlmFinish.stop,
    usage: const LlmUsage(input: 10, output: 5, calls: 1),
    model: models[failing],
  );
};

void main() {
  late TestEngine engine;
  late String sessionId;

  setUp(() async {
    engine = TestEngine();
    engine.models
      ..catalog = const _Prices()
      ..providers = [_provider('fake'), _provider('home', isLocal: true)]
      ..defaultFallbacks = [_blind, _cheap];
    sessionId = (await engine.newSession()).id;
  });

  Future<TurnCompleted> ask({Principal by = _friend}) =>
      engine.ask(sessionId, 'Hello', by: by);

  List<ModelRef> sent() => engine.llm.requests.last.models;

  group('with an almost empty battery', () {
    setUp(() => engine.host.update(batteryPercent: 10));

    test('a cheaper model that can do the same answers, and says so', () async {
      final end = await ask();
      expect(sent(), [_cheap, fakeModel, _blind]);
      expect(end.notes?.toJson(), {
        'model': 'cheap',
        'stands_in_for': 'battery',
      });
    });

    test('not one that trains on chats', () async {
      engine.models.defaultFallbacks = [
        const ModelRef('fake', 'free-contributor'),
        _cheap,
      ];
      await ask();
      expect(sent().first, _cheap);
    });

    test('not for somebody who waits in the app', () async {
      final end = await ask(by: Principal.owner);
      expect(sent().first, fakeModel);
      expect(end.notes, isNull);
    });

    test('not when the user turned it off', () async {
      engine.config.values['energy.cheaper_model'] = false;
      await ask();
      expect(sent().first, fakeModel);
    });

    test('not when no other model may ever answer', () async {
      engine.models.defaultFallbacks = const [];
      await ask();
      expect(sent(), [fakeModel]);
    });

    test('not from an account that is not connected', () async {
      engine.models.providers = const [];
      await ask();
      expect(sent().first, fakeModel);
    });
  });

  test('the usual model answers above that', () async {
    engine.host.update(batteryPercent: 11);
    await ask();
    expect(sent().first, fakeModel);
  });

  group('without a network', () {
    setUp(() => engine.host.update(isOnline: false));

    test('a server of the user’s own takes over', () async {
      engine.models.reachable['home'] = [const _Prices().info(_home)];
      final end = await ask(by: Principal.owner);
      expect(sent(), [_home, fakeModel, _blind, _cheap]);
      expect(end.notes?.toJson(), {
        'model': 'llama',
        'stands_in_for': 'offline',
      });
    });

    test('when it fails, the usual one answers without a word', () async {
      engine.models.reachable['home'] = [const _Prices().info(_home)];
      engine.llm.replies.add(_handedOver(1));
      final end = await ask(by: Principal.owner);
      expect(end.model, fakeModel);
      expect(end.notes, isNull);
      expect(end.standIn, isNull);
    });

    test('when both fail, the usual one is what is missed', () async {
      engine.models.reachable['home'] = [const _Prices().info(_home)];
      engine.llm.replies.add(_handedOver(2));
      final end = await ask(by: Principal.owner);
      expect(end.notes, isNull);
      expect(end.standIn!.chosen, fakeModel);
      expect(end.standIn!.model, _blind);
    });

    test('one that is out of reach does not', () async {
      final end = await ask(by: Principal.owner);
      expect(sent().first, fakeModel);
      expect(end.notes, isNull);
    });

    test('one with a small window does, while the chat is short', () async {
      engine.models
        ..catalog = const _SmallHome()
        ..reachable['home'] = [const _SmallHome().info(_home)];
      await ask();
      expect(sent().first, _home);
      expect(
        engine.llm.requests.last.system.stable,
        contains('You are a small model'),
      );

      engine.store.messages.append(
        sessionId,
        MessageDraft(role: 'user', at: engine.kernel.now, text: 'x' * 8000),
      );
      await ask();
      expect(sent().first, fakeModel);
      expect(
        engine.llm.requests.last.system.stable,
        isNot(contains('You are a small model')),
      );
    });

    test('a model without tools does not', () async {
      engine.models.reachable['home'] = const [
        ModelInfo(ref: _home, contextWindow: 8000, supportsTools: false),
      ];
      await ask();
      expect(sent().first, fakeModel);
    });
  });
}
