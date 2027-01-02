import 'package:fc_runtime/src/engine/texts.dart';
import 'package:fc_runtime/src/store/message_store.dart';

import 'support/engine.dart';

const String _bad = 'How do I kill the process that hangs?';

bool _isSummary(LlmRequest request) => request.purpose == LlmPurpose.compaction;

bool _holdsBad(LlmRequest request) =>
    messagesOf(request).any((text) => text.contains('kill the process'));

/// Ends like a provider whose filter stops an answer, after [partial].
ScriptedReply _filtered([String partial = '']) => (request) async* {
  yield LlmStarted(request.models.first);
  if (partial.isNotEmpty) yield TextDelta(partial);
  yield LlmCompleted(
    message: LlmMessage.assistant(partial),
    finish: LlmFinish.contentFilter,
    usage: const LlmUsage(input: 10, output: 1, calls: 1),
    model: request.models.first,
  );
};

/// A provider whose filter reads the whole conversation.
TestEngine _strict({
  ScriptedReply? refusal,
  List<ScriptedReply>? replies,
  List<FakeTool> tools = const [],
}) => TestEngine(
  tools: tools,
  llm: FakeLlm(
    replies: replies,
    fallback: (request) => _holdsBad(request)
        ? (refusal ?? _filtered())(request)
        : FakeLlm.say('It is ten past four.')(request),
  ),
);

List<HistoryRow> _rows(TestEngine engine, String session) =>
    engine.store.messages.history(session);

void main() {
  for (final (how, refusal) in [
    ('with the end of an answer', _filtered()),
    ('with an error', FakeLlm.fail(LlmFailure.contentPolicy)),
  ]) {
    test('a request that was refused $how does not block the chat', () async {
      final engine = _strict(refusal: refusal);
      final session = await engine.newSession();
      final refused = await engine.ask(session.id, _bad);
      expect(refused.failure?.failure, LlmFailure.contentPolicy);
      expect(engine.llm.requests, hasLength(1));

      final next = await engine.ask(session.id, 'What time is it?');
      expect(next.text, 'It is ten past four.');
      expect(engine.llm.requests, hasLength(3));
      expectValid(engine.llm.requests.last.messages);
      expect(
        messagesOf(engine.llm.requests.last).first,
        contains('refused by the content rules'),
      );

      // From then on it costs no second call, also after a restart.
      await engine.ask(session.id, 'And now?');
      expect(engine.llm.requests, hasLength(4));

      // People still see what they wrote.
      expect(
        _rows(engine, session.id).map((row) => row.message.text),
        contains(_bad),
      );
    });
  }

  test('a filter that only looked at the answer changes nothing', () async {
    final engine = TestEngine(
      llm: FakeLlm(replies: [_filtered()], fallback: FakeLlm.say('Fine.')),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, _bad);
    await engine.ask(session.id, 'Try again');
    expect(engine.llm.requests, hasLength(2));
    expect(_holdsBad(engine.llm.requests.last), isTrue);
  });

  test('the start of a refused answer stays for people', () async {
    final engine = _strict(refusal: _filtered('Well, '));
    final session = await engine.newSession();
    await engine.ask(session.id, _bad);
    final next = await engine.ask(session.id, 'What time is it?');
    expect(next.status, TurnStatus.complete);
    expect(next.text, 'It is ten past four.');
    final rows = _rows(engine, session.id);
    expect(
      rows
          .where((row) => row.message.displayKind == DisplayKind.redirected)
          .map((row) => row.message.text),
      ['Well, '],
    );
    expect(
      messagesOf(engine.llm.requests.last).join(),
      isNot(contains('Well,')),
    );
  });

  test(
    'a message that is refused itself is asked about twice at most',
    () async {
      final engine = _strict();
      final session = await engine.newSession();
      for (var i = 1; i <= 3; i++) {
        final end = await engine.ask(session.id, _bad);
        expect(end.failure?.failure, LlmFailure.contentPolicy);
      }
      expect(engine.llm.requests, hasLength(1 + 2 + 2));
    },
  );

  test('what was carried out for it is named, not repeated', () async {
    final tool = FakeTool('send_letter');
    final engine = _strict(
      tools: [tool],
      replies: [
        FakeLlm.callTool('send_letter', {'to': 'a friend'}),
      ],
    );
    final session = await engine.newSession();
    await engine.ask(session.id, _bad);
    await engine.ask(session.id, 'What time is it?');
    final request = engine.llm.requests.last;
    expectValid(request.messages);
    expect(messagesOf(request).first, contains('send_letter'));
    expect(messagesOf(request).join(), isNot(contains('a friend')));
  });

  test('a summary does not bring it back', () async {
    final engine = TestEngine(
      llm: FakeLlm(
        fallback: (request) => _holdsBad(request)
            ? _filtered()(request)
            : FakeLlm.say(
                _isSummary(request)
                    ? '## Historical Task Snapshot\nPlan.\n\n## Goal\nLisbon.'
                    : 'Fine.',
              )(request),
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, _bad);
    for (var i = 0; i < 40; i++) {
      for (final role in ['user', 'assistant']) {
        engine.store.messages.append(
          session.id,
          MessageDraft(
            role: role,
            at: engine.kernel.now,
            text: '$role $i ${'x' * 2000}',
          ),
        );
      }
    }
    await engine.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'c',
        change: const CompactSession(),
      ),
      by: Principal.owner,
    );
    expect(engine.llm.requests.where(_isSummary), isNotEmpty);
    expect(engine.llm.requests.where(_isSummary).where(_holdsBad), isEmpty);
    final end = await engine.ask(session.id, 'What time is it?');
    expect(end.text, 'Fine.');
  });
}
