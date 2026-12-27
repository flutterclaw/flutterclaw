import 'dart:async';

import 'package:fc_runtime/src/engine/texts.dart';
import 'package:fc_runtime/src/store/message_store.dart';

import 'support/engine.dart';

/// What the user may do with a conversation while a turn that was cut off by the
/// end of the process waits to go on, or for their decision.
void main() {
  var requests = 0;
  Future<MutationReceipt> change(
    TestEngine engine,
    String sessionId,
    SessionChange change,
  ) => engine.sessions.mutate(
    SessionMutation(
      sessionId: sessionId,
      requestId: 'change-${requests++}',
      change: change,
    ),
    by: Principal.owner,
  );

  /// Sends once per turn, and answers when it knows the result.
  ScriptedReply model() => (request) {
    final last = request.messages.last;
    final asks = last.parts.whereType<TextPart>().any(
      (part) => part.text.contains('Tell Ben'),
    );
    return asks && last.role == LlmRole.user
        ? FakeLlm.callTool('send', {})(request)
        : FakeLlm.say('Done.')(request);
  };

  /// A new process in which the turn cannot run yet, because the app is in the
  /// background. The message was sent; [isUndecided] when nobody knows whether
  /// it was.
  Future<({TestEngine engine, String sessionId, Admission admission})> restart({
    required bool isUndecided,
  }) async {
    final home = newHome();
    var calls = 0;
    final first = TestEngine(
      home: home,
      tools: [
        FakeTool(
          'send',
          risk: ToolRisk.outbound,
          handler: (_, _) => isUndecided
              ? Completer<ToolResult>().future
              : Future.value(const ToolResult(text: 'Sent.')),
        ),
      ],
      llm: FakeLlm(
        fallback: (request) => calls++ == 0
            ? FakeLlm.callTool('send', {})(request)
            : FakeLlm.hang()(request),
      ),
    );
    final session = await first.newSession(
      key: 'agent:default:telegram:direct:7',
    );
    final admission = await first.submit(session.id, 'Tell Ben');
    await first.until(
      () => isUndecided
          ? first.toolBox.contexts.isNotEmpty
          : first.llm.requests.length == 2,
    );
    final second = TestEngine(
      home: crashImage(home, 'image'),
      tools: [FakeTool('send', risk: ToolRisk.outbound)],
      llm: FakeLlm(fallback: model()),
      isStarted: false,
      seed: 2,
    );
    second.host.leases.isRefusing = true;
    second.host.update(isForeground: false);
    second.prompts.start();
    await second.settled();
    expect(
      second.prompts.find(admission.id)!.status,
      isUndecided ? AdmissionStatus.unknown : AdmissionStatus.queued,
    );
    return (engine: second, sessionId: session.id, admission: admission);
  }

  Future<void> comeBack(TestEngine engine) async {
    engine.host.leases.isRefusing = false;
    engine.host.update(isForeground: true);
    await engine.settled();
    await engine.settled();
  }

  for (final isUndecided in [false, true]) {
    group(isUndecided ? 'Undecided' : 'Waiting to go on', () {
      late TestEngine engine;
      late String sessionId;
      late Admission admission;
      setUp(() async {
        final restarted = await restart(isUndecided: isUndecided);
        engine = restarted.engine;
        sessionId = restarted.sessionId;
        admission = restarted.admission;
      });

      void expectAbandoned() {
        final ended = engine.prompts.find(admission.id)!;
        expect(ended.outcome, AdmissionOutcome.interrupted);
        expect(engine.toolBox.contexts, isEmpty, reason: 'sent twice');
        expect(engine.llm.requests, isEmpty);
        expect(engine.sessions.snapshot(sessionId).pending, isEmpty);
        final last = engine.events.whereType<SessionStateChanged>().lastWhere(
          (event) => event.sessionId == sessionId,
        );
        expect(last.pending, isEmpty);
      }

      test('it ends with a reset, and does not begin anew in the next '
          'session', () async {
        final waiting = await engine.submit(sessionId, 'What time is it?');
        final receipt = await change(engine, sessionId, const ResetSession());
        final next = receipt.targetSessionId!;
        expect(engine.prompts.find(waiting.id)!.sessionId, next);
        final old = engine.transcript(sessionId);
        expect(old.first, 'user: Tell Ben');
        await comeBack(engine);
        await engine.turnEnd(waiting.id);

        expect(
          engine.prompts.find(admission.id)!.outcome,
          AdmissionOutcome.interrupted,
        );
        expect(engine.prompts.find(admission.id)!.sessionId, sessionId);
        expect(engine.toolBox.contexts, isEmpty, reason: 'sent twice');
        expect(engine.transcript(sessionId), old);
        expect(engine.transcript(next), [
          'user: What time is it?',
          'assistant: Done.',
        ]);
      });

      test('it ends when the user takes its message back', () async {
        final message = engine.sessions
            .messages(sessionId, const MessageQuery())
            .messages
            .first;
        await change(engine, sessionId, RewindSession(message.id));
        await comeBack(engine);
        expectAbandoned();
        expect(engine.transcript(sessionId), isEmpty);
        // Nothing of it is left behind.
        await engine.ask(sessionId, 'Hello');
        expect(engine.lastMessages, [endsWith('\nHello')]);
      });

      test('it survives a compaction that takes its messages out of '
          'sight', () async {
        final messages = engine.store.messages;
        final later = messages.append(
          sessionId,
          MessageDraft(role: 'user', at: engine.kernel.now, text: 'Later'),
        );
        messages.compact(
          sessionId,
          firstKeptId: later,
          summary: MessageDraft(
            role: 'user',
            at: engine.kernel.now,
            text: 'Summary',
            displayKind: DisplayKind.compaction,
          ),
        );
        if (isUndecided) {
          await engine.prompts.resolveUnknown(admission.id, retry: true);
        }
        await comeBack(engine);
        final end = await engine.turnEnd(admission.id);
        expect(end.status, TurnStatus.complete);
        final request = engine.llm.requests.first;
        expectValid(request.messages);
        expect(messagesOf(request), [
          'user: Summary',
          'user: Later',
          'user: ${Nudge.returnTo('Tell Ben')}',
        ]);
      });
    });
  }

  test('calls that had not begun are not made when others came after the '
      'turn', () async {
    final home = newHome();
    final first = TestEngine(
      home: home,
      tools: [
        FakeTool(
          'send',
          risk: ToolRisk.outbound,
          handler: (_, _) => Completer<ToolResult>().future,
        ),
      ],
      llm: FakeLlm(
        fallback: FakeLlm.callTools(const [
          ToolCallPart(id: 'a', name: 'send', argumentsJson: '{"to":"Ana"}'),
          ToolCallPart(id: 'b', name: 'send', argumentsJson: '{"to":"Ben"}'),
        ]),
      ),
    );
    final session = await first.newSession();
    final admission = await first.submit(session.id, 'Tell both');
    await first.until(() => first.toolBox.contexts.isNotEmpty);
    final engine = TestEngine(
      home: crashImage(home, 'image'),
      tools: [FakeTool('send', risk: ToolRisk.outbound)],
      llm: FakeLlm(fallback: FakeLlm.say('As you like.')),
      seed: 2,
    );
    await engine.ask(session.id, 'Nothing for Ben, please');
    final told = engine.lastMessages;
    await engine.prompts.resolveUnknown(admission.id, retry: true);
    await engine.turnEnd(admission.id);
    expect(engine.toolBox.contexts, isEmpty);
    expectValid(engine.llm.requests.last.messages);
    expect(
      engine.lastMessages.take(told.length),
      told,
      reason: 'what the model has read must not change',
    );
    expect(
      [for (final end in engine.events.whereType<ToolCompleted>()) end.callId],
      ['b'],
      reason: 'a client that listens must hear of the result, too',
    );
  });

  test('nor when an earlier request went on first', () async {
    Future<ToolResult> hang(Object? _, Object? _) =>
        Completer<ToolResult>().future;
    final home = newHome();
    final first = TestEngine(
      home: home,
      tools: [FakeTool('send', risk: ToolRisk.outbound, handler: hang)],
      llm: FakeLlm(
        fallback: FakeLlm.callTools(const [
          ToolCallPart(id: 'a', name: 'send', argumentsJson: '{}'),
        ]),
      ),
    );
    final session = await first.newSession();
    final undecided = await first.submit(session.id, 'Tell Ana');
    await first.until(() => first.toolBox.contexts.isNotEmpty);
    final secondHome = crashImage(home, 'second');
    final second = TestEngine(
      home: secondHome,
      tools: [FakeTool('look', handler: hang)],
      llm: FakeLlm(
        fallback: FakeLlm.callTools(const [
          ToolCallPart(id: 'b', name: 'look', argumentsJson: '{}'),
        ]),
      ),
      seed: 2,
    );
    final latest = await second.submit(session.id, 'Look it up');
    await second.until(() => second.toolBox.contexts.isNotEmpty);
    final engine = TestEngine(
      home: crashImage(secondHome, 'third'),
      tools: [FakeTool('look')],
      llm: FakeLlm(fallback: FakeLlm.say('Done.')),
      isStarted: false,
      seed: 3,
    );
    engine.host.leases.isRefusing = true;
    engine.prompts.start();
    await engine.prompts.resolveUnknown(undecided.id, retry: true);
    engine.host.leases.isRefusing = false;
    await engine.turnEnd(undecided.id);
    await engine.turnEnd(latest.id);
    expect(engine.toolBox.contexts, isEmpty);
    final [before, after] = engine.llm.requests;
    expect(messagesOf(after).take(before.messages.length), messagesOf(before));
    expectValid(after.messages);
  });

  test('a turn before the message that is taken back still goes on', () async {
    final (:engine, :sessionId, :admission) = await restart(isUndecided: true);
    engine.host.leases.isRefusing = false;
    final next = await engine.ask(sessionId, 'Something else');
    await change(engine, sessionId, RewindSession(next.userMessageId!));
    expect(engine.prompts.find(admission.id)!.status, AdmissionStatus.unknown);
    await engine.prompts.resolveUnknown(admission.id, retry: true);
    final end = await engine.turnEnd(admission.id);
    expect(end.status, TurnStatus.complete);
    expect(engine.toolBox.contexts, isEmpty, reason: 'sent twice');
    expectValid(engine.llm.requests.last.messages);
  });
}
