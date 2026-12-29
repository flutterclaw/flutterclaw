import 'support/engine.dart';

const ModelRef _other = ModelRef('other', 'big');
const ModelRef _third = ModelRef('third', 'small');

/// The first [failing] models of the request do not answer, and the next one
/// says [text] or calls [tool].
ScriptedReply _handedOver(
  String text, {
  int failing = 1,
  LlmFailure failure = LlmFailure.overloaded,
  String? tool,
}) => (request) async* {
  final models = request.models;
  yield LlmStarted(models.first);
  for (var i = 0; i < failing; i++) {
    final error = LlmException(failure, 'Scripted');
    if (i + 1 >= models.length) throw error;
    yield LlmModelChanged(from: models[i], to: models[i + 1], error: error);
  }
  if (text.isNotEmpty) yield TextDelta(text);
  yield LlmCompleted(
    message: LlmMessage(LlmRole.assistant, [
      if (text.isNotEmpty) TextPart(text),
      if (tool != null) ToolCallPart(id: 'c1', name: tool, argumentsJson: '{}'),
    ]),
    finish: tool == null ? LlmFinish.stop : LlmFinish.toolCalls,
    usage: const LlmUsage(input: 10, output: 5, calls: 1),
    model: models[failing],
  );
};

void main() {
  StandIn? told(TestEngine engine, String sessionId, TurnCompleted end) =>
      StandIn.of(engine.sessions.message(sessionId, end.replyMessageId!)!);

  test('the rest of the turn stays with the model that answers', () async {
    final engine = TestEngine(
      tools: [FakeTool('look')],
      llm: FakeLlm(replies: [_handedOver('', tool: 'look')]),
    );
    engine.models.defaultFallbacks = const [_other];
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Look');
    expect(engine.llm.requests.last.models, const [_other, fakeModel]);
    expect(end.model, _other);
    final standIn = told(engine, session.id, end)!;
    expect(end.standIn!.toJson(), standIn.toJson());
    expect(
      standIn.describe(const Phrases()),
      'big answered, because fake-model did not. The AI provider is '
      'overloaded. This usually passes within a minute.',
    );

    await engine.ask(session.id, 'And now?');
    expect(engine.llm.requests.last.models, const [fakeModel, _other]);
  });

  test('is told once, until something else happens', () async {
    final engine = TestEngine(
      llm: FakeLlm(
        replies: [
          _handedOver('One.'),
          _handedOver('Two.'),
          _handedOver('Three.', failure: LlmFailure.billing),
          _handedOver('Four.', failure: LlmFailure.billing),
          FakeLlm.say('Five.'),
          _handedOver('Six.', failure: LlmFailure.billing),
          _handedOver('Seven.', failing: 2, failure: LlmFailure.billing),
        ],
      ),
    );
    engine.models.defaultFallbacks = const [_other, _third];
    final session = await engine.newSession();
    final news = [
      for (var i = 0; i < 7; i++)
        told(engine, session.id, await engine.ask(session.id, 'Go'))?.isNews,
    ];
    expect(news, [true, false, true, false, null, true, true]);
  });

  test('when all of them fail, the first reason is told', () async {
    final engine = TestEngine(
      llm: FakeLlm(replies: [_handedOver('', failing: 3)]),
    );
    engine.models.defaultFallbacks = const [_other, _third];
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Go');
    expect(end.status, TurnStatus.error);
    expect(end.failure!.failure, LlmFailure.overloaded);
    expect(end.standIn, isNull);
  });

  test('a messenger tells the owner, and nobody else', () async {
    for (final canApprove in [true, false]) {
      final engine = TestEngine(llm: FakeLlm(replies: [_handedOver('Hi.')]));
      engine.models.defaultFallbacks = const [_other];
      final by = Principal(
        id: 'chat',
        surface: Surface.directMessage,
        canApprove: canApprove,
      );
      final session = await engine.newSession(by: by);
      await engine.ask(
        session.id,
        'Hello',
        by: by,
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      );
      final sent = [
        for (final delivery in engine.store.deliveries.open)
          delivery.message.text,
      ];
      expect(sent.first, 'Hi.');
      expect(sent, hasLength(canApprove ? 2 : 1));
      if (canApprove) expect(sent.last, startsWith('big answered'));
    }
  });
}
