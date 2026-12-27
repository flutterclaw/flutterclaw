import 'support/engine.dart';

/// The state of a provider refers to the pieces of the answer it came with by
/// their place. With any other pieces it would describe something else, and the
/// provider would refuse the whole conversation.
void main() {
  const thought = {
    'state': {'type': 'thinking', 'signature': 's'},
  };
  Map<String, Object?> piece(int place) => {'part': place, 'signed': 's$place'};
  ToolCallPart call(String id) =>
      ToolCallPart(id: id, name: 'read', argumentsJson: '{}');

  Stream<LlmEvent> Function(LlmRequest) answer(
    List<ContentPart> parts,
    List<Map<String, Object?>> items,
  ) => (request) async* {
    for (final part in parts.whereType<TextPart>()) {
      if (part.text.isNotEmpty) yield TextDelta(part.text);
    }
    yield LlmCompleted(
      message: LlmMessage(
        LlmRole.assistant,
        parts,
        replay: ReplayState(
          format: 'wire',
          host: 'host',
          model: 'model',
          items: items,
        ),
      ),
      finish: parts.any((part) => part is ToolCallPart)
          ? LlmFinish.toolCalls
          : LlmFinish.stop,
      usage: const LlmUsage(input: 10, output: 5, calls: 1),
      model: request.models.first,
    );
  };

  List<String> piecesOf(LlmMessage message) => [
    for (final part in message.parts)
      switch (part) {
        TextPart(:final text) => 'text "$text"',
        ToolCallPart(:final id) => 'call $id',
        _ => '$part',
      },
  ];

  for (final (what, parts, items) in [
    (
      'text, calls',
      [const TextPart('I look.'), call('a'), call('b')],
      [thought, piece(0), piece(1), piece(2)],
    ),
    (
      'text, a call, more text, another call',
      [
        const TextPart('First here. '),
        call('a'),
        const TextPart('Then there.'),
        call('b'),
      ],
      [thought, piece(0), piece(1), thought, piece(2), piece(3)],
    ),
    (
      'a line break, a call',
      [const TextPart('\n'), call('a')],
      [piece(0), piece(1)],
    ),
    (
      'text, a thought, more text',
      [const TextPart('Let me see. '), const TextPart('It is four.')],
      [thought, piece(0), thought, piece(1)],
    ),
    (
      'text, an empty piece with a signature',
      [const TextPart('It is four.'), const TextPart('')],
      [piece(0), piece(1)],
    ),
  ]) {
    test('goes back with the same pieces: $what', () async {
      final engine = TestEngine(
        tools: [FakeTool('read')],
        llm: FakeLlm(replies: [answer(parts, items)]),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      await engine.ask(session.id, 'And now?');
      final sent = engine.llm.requests.last.messages[1];
      expect(sent.replay!.items, items);
      expect(piecesOf(sent), piecesOf(LlmMessage(LlmRole.assistant, parts)));
      expectValid(engine.llm.requests.last.messages);
    });
  }

  for (final failure in [LlmFailure.replayInvalid, LlmFailure.formatError]) {
    test('is given up when the provider refuses it: ${failure.name}', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            answer([const TextPart('It is four.')], [thought, piece(0)]),
            FakeLlm.fail(failure),
          ],
        ),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      final end = await engine.ask(session.id, 'And now?');
      expect(end.status, TurnStatus.complete);
      await engine.ask(session.id, 'Really?');
      expect(
        [
          for (final request in engine.llm.requests.skip(1))
            request.messages[1].replay == null,
        ],
        [false, true, true],
      );
    });
  }

  test('a refusal that has nothing to do with it ends the turn', () async {
    final engine = TestEngine(
      llm: FakeLlm(replies: [FakeLlm.fail(LlmFailure.formatError)]),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Go');
    expect(end.failure!.failure, LlmFailure.formatError);
    expect(engine.llm.requests, hasLength(1));
  });

  test('does not go back without the calls that were not made', () async {
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('read', {}),
          answer(
            [const TextPart('I need one more.'), call('b')],
            [piece(0), thought, piece(1)],
          ),
        ],
      ),
    );
    final session = await engine.newSession(maxTurns: 1);
    final end = await engine.ask(session.id, 'Go');
    expect(end.text, 'I need one more.');
    await engine.ask(session.id, 'And now?');
    final sent = engine.llm.requests.last.messages.lastWhere(
      (message) => message.role == LlmRole.assistant,
    );
    expect(sent.text, 'I need one more.');
    expect(sent.replay, isNull);
  });
}
