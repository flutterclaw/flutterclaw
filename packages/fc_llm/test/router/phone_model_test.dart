import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

const ModelRef _model = ModelRef(phoneProviderId, 'gemini-nano');

ProviderConfig _phone(PhoneModel model) {
  final info = phoneProviderInfo(model.state!);
  return ProviderConfig(
    id: info.id,
    name: info.name,
    baseUrl: info.baseUrl,
    wire: info.wire,
    isLocal: true,
  );
}

Harness _harness(
  FakePhoneModel model, {
  List<ProviderConfig> others = const [],
  Duration silenceLimit = const Duration(seconds: 5),
}) {
  final harness = Harness(
    providers: [_phone(model), ...others],
    credentials: [],
    phoneModel: model,
    // It needs no network.
    environment: TestEnvironment(isOnline: false),
    silenceLimit: silenceLimit,
  );
  addTearDown(harness.close);
  return harness;
}

PhoneModelState _state({
  PhoneModelReadiness readiness = PhoneModelReadiness.ready,
  bool takesTools = true,
}) => PhoneModelState(
  id: 'gemini-nano',
  name: 'Gemini Nano',
  readiness: readiness,
  contextWindow: 4000,
  takesTools: takesTools,
);

void main() {
  test('it answers without a network and without a key', () async {
    final phone = FakePhoneModel()
      ..answers = const [
        [
          PhoneModelText('Hel'),
          PhoneModelText('lo.'),
          PhoneModelEnd(inputTokens: 20, outputTokens: 3),
        ],
      ];
    final outcome = await _harness(phone).run(ask([_model]));
    expect(outcome.text, 'Hello.');
    final end = outcome.completed;
    expect(end.message.text, 'Hello.');
    expect(end.finish, LlmFinish.stop);
    expect(end.usage.input, 20);
    expect(end.usage.output, 3);
    expect(end.model, _model);
    expect(phone.requests.single.system, 'Be kind.');
    expect(phone.requests.single.turns.single.text, 'Hello');
  });

  test('its calls are handed over, and it reads the results', () async {
    final phone = FakePhoneModel()
      ..answers = const [
        [
          PhoneModelEnd(
            calls: [
              PhoneModelCall(
                id: '',
                name: 'read_file',
                argumentsJson: '{"path":"a"}',
              ),
            ],
          ),
        ],
      ];
    final harness = _harness(phone);
    final first = await harness.run(ask([_model], tools: [readFile]));
    expect(first.completed.finish, LlmFinish.toolCalls);
    final call = first.completed.message.toolCalls.single;
    expect(call.id, isNotEmpty);
    expect(call.argumentsJson, '{"path":"a"}');
    final tool = phone.requests.single.tools.single;
    expect(tool.name, 'read_file');
    expect(tool.parametersJson, contains('"required":["path"]'));

    phone.answers = const [
      [PhoneModelText('Done.'), PhoneModelEnd()],
    ];
    await harness.run(
      ask(
        [_model],
        tools: [readFile],
        messages: [
          LlmMessage.user('Read it'),
          LlmMessage.user('please'),
          first.completed.message,
          LlmMessage(LlmRole.tool, [
            ToolResultPart(
              callId: call.id,
              toolName: call.name,
              parts: const [TextPart('text')],
            ),
          ]),
        ],
      ),
    );
    final [question, calls, result] = phone.requests.last.turns;
    expect(question.text, 'Read it\n\nplease');
    expect(calls.calls.single.id, call.id);
    expect(result.role, LlmRole.tool);
    expect(result.text, 'text');
    expect(result.callId, call.id);
    expect(result.toolName, 'read_file');
  });

  test('one that takes no tools is told so and still talks', () async {
    final phone = FakePhoneModel(state: _state(takesTools: false));
    final harness = _harness(phone);
    final outcome = await harness.run(ask([_model], tools: [readFile]));
    expect(outcome.text, 'Hello.');
    expect(phone.requests.single.tools, isEmpty);
    expect(phone.requests.single.system, contains('You cannot use tools'));
    expect(harness.router.catalog.modelsOf(phoneProviderId), hasLength(1));
  });

  test('it is offered only on a phone that has it', () {
    final phone = FakePhoneModel();
    final harness = _harness(phone);
    Iterable<String> ids() => harness.router.knownProviders.map((p) => p.id);
    expect(ids(), contains(phoneProviderId));
    final info = harness.router.catalog.info(_model);
    expect(info.name, 'Gemini Nano');
    expect(info.contextWindow, 4000);
    expect(info.isEstimate, isFalse);
    phone.state = null;
    expect(ids(), isNot(contains(phoneProviderId)));
    expect(harness.router.catalog.modelsOf(phoneProviderId), isEmpty);
  });

  for (final (readiness, code) in [
    (PhoneModelReadiness.off, phoneModelOffCode),
    (PhoneModelReadiness.missing, phoneModelMissingCode),
    (PhoneModelReadiness.loading, phoneModelLoadingCode),
  ]) {
    test('while it is ${readiness.name} it is not asked', () async {
      final phone = FakePhoneModel(state: _state(readiness: readiness));
      final harness = _harness(phone);
      final outcome = await harness.run(ask([_model]));
      expect(outcome.error.failure, LlmFailure.notConfigured);
      expect(outcome.error.code, code);
      expect(phone.requests, isEmpty);
      await expectLater(
        harness.router.check(_phone(phone)),
        throwsA(isA<LlmException>().having((e) => e.code, 'code', code)),
      );
    });
  }

  test('Stop stops it', () async {
    final phone = FakePhoneModel()..isEndless = true;
    final cancel = CancelToken();
    final events = _harness(phone).router
        .generate(ask([_model], cancel: cancel));
    final outcome = Outcome.of(
      events.map((event) {
        if (event is TextDelta) cancel.cancel();
        return event;
      }),
    );
    expect((await outcome).error.failure, LlmFailure.cancelled);
    await pumpEventQueue();
    expect(phone.stopped, 1);
  });

  test('one that says nothing any more is given up', () async {
    final phone = FakePhoneModel()..isEndless = true;
    final harness = _harness(
      phone,
      silenceLimit: const Duration(milliseconds: 10),
    );
    final outcome = await harness.run(ask([_model]));
    expect(outcome.error.failure, LlmFailure.timeout);
    expect(outcome.error.partialText, 'Hello.');
  });

  test('a request for a large model is not handed to it', () async {
    final phone = FakePhoneModel();
    final harness = _harness(phone);
    final outcome = await harness.run(
      ask(const [ModelRef('gone', 'big'), _model], text: 'word ' * 5000),
    );
    expect(outcome.error.failure, LlmFailure.notConfigured);
    expect(phone.requests, isEmpty);

    final short = await harness.run(
      ask(const [ModelRef('gone', 'big'), _model]),
    );
    expect(short.text, 'Hello.');
  });
}
