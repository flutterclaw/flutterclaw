import 'dart:async';

import 'support/engine.dart';

const Principal _ana = Principal(
  id: 'whatsapp:7',
  surface: Surface.directMessage,
  label: 'Ana',
  canApprove: true,
);
const DeliveryTarget _chat = DeliveryTarget(channel: 'whatsapp', chatId: '7');
const String _context = 'Through WhatsApp';

/// What a person writes in a messenger while the agent works for them there.
void main() {
  /// A turn of Ana whose tool runs.
  Future<({TestEngine engine, String session, Admission first})> working({
    required Future<ToolResult> until,
    ToolRisk risk = ToolRisk.read,
    String? home,
    List<ScriptedReply> then = const [],
    Principal by = _ana,
    DeliveryTarget? deliver = _chat,
  }) async {
    final engine = TestEngine(
      home: home,
      tools: [FakeTool('book', risk: risk, handler: (_, _) => until)],
      llm: FakeLlm(replies: [FakeLlm.callTool('book', {}), ...then]),
    );
    final session = await engine.newSession(source: 'whatsapp');
    final first = await engine.submit(
      session.id,
      'A table for Monday',
      by: by,
      deliver: deliver,
    );
    await engine.until(() => engine.toolBox.contexts.isNotEmpty);
    return (engine: engine, session: session.id, first: first);
  }

  PromptSubmission prompt(
    String session, {
    DeliveryTarget deliver = _chat,
    List<Attachment> attachments = const [],
  }) => PromptSubmission(
    sessionId: session,
    submissionId: 'e2',
    text: 'No, for Tuesday',
    context: _context,
    externalId: 'e2',
    deliver: deliver,
    attachments: attachments,
  );

  bool isTaken(TestEngine engine, String session) =>
      engine.prompts.hasTaken(sessionId: session, submissionId: 'e2', by: _ana);

  List<Admission> waiting(TestEngine engine, String session) => [
    for (final admission in engine.store.admissions.open(session))
      if (admission.status == AdmissionStatus.queued) admission,
  ];

  test('is known as taken before and after the model has read it', () async {
    final tool = Completer<ToolResult>();
    final (:engine, :session, :first) = await working(until: tool.future);
    expect(isTaken(engine, session), isFalse);
    expect(await engine.prompts.correct(prompt(session), by: _ana), isTrue);
    expect(isTaken(engine, session), isTrue);
    tool.complete(const ToolResult(text: 'Done.'));
    await engine.turnEnd(first.id);
    await engine.settled();
    expect(engine.lastMessages.last, contains('No, for Tuesday'));
    expect(engine.llm.requests, hasLength(2));
    expect(isTaken(engine, session), isTrue);
  });

  for (final isFailure in [true, false]) {
    final how = isFailure ? 'fails' : 'is cut short by the phone';
    test('becomes the next prompt as it was sent when the turn $how', () async {
      final tool = Completer<ToolResult>();
      final end = Completer<void>();
      final (:engine, :session, first: _) = await working(
        until: tool.future,
        then: [
          if (isFailure)
            (request) async* {
              await end.future;
              yield* FakeLlm.fail(LlmFailure.billing)(request);
            }
          else
            FakeLlm.hang(),
          FakeLlm.say('For Tuesday then.'),
        ],
      );
      tool.complete(const ToolResult(text: 'Done.'));
      await engine.until(() => engine.llm.requests.length == 2);
      await engine.prompts.correct(prompt(session), by: _ana);
      if (isFailure) {
        end.complete();
      } else {
        unawaited(
          engine.prompts.interrupt(
            session,
            holdQueue: false,
            reason: StopReason.thermal,
          ),
        );
      }
      await engine.until(() => engine.llm.requests.length == 3);
      await engine.settled();
      final asked = engine.prompts.findSubmission(
        sessionId: session,
        submissionId: 'e2',
        by: _ana,
      )!;
      final stored = engine.store.admissions.promptOf(asked.id);
      expect(stored.context, _context);
      expect(stored.deliver, isNotNull);
      expect(stored.externalId, 'e2');
      expect(engine.lastMessages.last, contains('No, for Tuesday'));
    });
  }

  test('waits with the queue when its author says stop', () async {
    final (:engine, :session, first: _) = await working(
      until: Completer<ToolResult>().future,
    );
    await engine.prompts.correct(prompt(session), by: _ana);
    await engine.prompts.interrupt(session);
    await engine.settled();
    expect(waiting(engine, session).single.submissionId, 'e2');
    expect(engine.prompts.isQueueHeld(session), isTrue);
    expect(isTaken(engine, session), isTrue);
  });

  test('goes on with a turn that a crash cut off', () async {
    final home = newHome();
    final (:engine, :session, first: _) = await working(
      until: Completer<ToolResult>().future,
      home: home,
    );
    await engine.prompts.correct(prompt(session), by: _ana);
    final second = TestEngine(
      home: crashImage(home, 'image'),
      tools: [FakeTool('book')],
    );
    expect(isTaken(second, session), isTrue);
    await second.until(() => second.count<TurnCompleted>() == 1);
    await second.settled();
    expect(second.lastMessages.last, contains('No, for Tuesday'));
    expect(second.count<TurnCompleted>(), 1);
  });

  test(
    'is answered when nobody has decided yet about a cut-off turn',
    () async {
      final home = newHome();
      final (:engine, :session, :first) = await working(
        until: Completer<ToolResult>().future,
        risk: ToolRisk.outbound,
        home: home,
      );
      await engine.prompts.correct(prompt(session), by: _ana);
      final second = TestEngine(
        home: crashImage(home, 'image'),
        tools: [FakeTool('book', risk: ToolRisk.outbound)],
        llm: FakeLlm(fallback: FakeLlm.say('For Tuesday then.')),
      );
      await second.until(() => second.count<TurnCompleted>() == 1);
      await second.settled();
      expect(second.prompts.find(first.id)!.status, AdmissionStatus.unknown);
      expect(second.store.admissions.notesOf(first.id), isEmpty);
      expect(second.lastMessages.last, contains('No, for Tuesday'));
    },
  );

  group('is refused', () {
    Future<bool> isTakenFrom({
      Principal by = _ana,
      Principal running = _ana,
      DeliveryTarget? asked = _chat,
      DeliveryTarget deliver = _chat,
      List<Attachment> attachments = const [],
      Future<void> Function(TestEngine engine, String session)? before,
    }) async {
      final (:engine, :session, first: _) = await working(
        until: Completer<ToolResult>().future,
        by: running,
        deliver: asked,
      );
      await before?.call(engine, session);
      final isTaken = await engine.prompts.correct(
        prompt(session, deliver: deliver, attachments: attachments),
        by: by,
      );
      expect(
        engine.store.admissions
            .open(session)
            .expand((each) => engine.store.admissions.notesOf(each.id)),
        hasLength(isTaken ? 1 : 0),
      );
      return isTaken;
    }

    test('from anybody but the one the turn works for', () async {
      const ben = Principal(id: 'whatsapp:8', surface: Surface.directMessage);
      const ana = Principal(id: 'whatsapp:7', surface: Surface.directMessage);
      const inGroup = Principal(id: 'whatsapp:7', surface: Surface.group);
      expect(await isTakenFrom(), isTrue);
      expect(await isTakenFrom(by: ben), isFalse);
      expect(await isTakenFrom(by: ana), isFalse, reason: 'other rights');
      expect(await isTakenFrom(by: inGroup, running: inGroup), isFalse);
      expect(
        await isTakenFrom(running: Principal.owner, asked: null),
        isFalse,
        reason: 'the owner asked in the app',
      );
    });

    test('from another chat, and with files', () async {
      const other = DeliveryTarget(channel: 'whatsapp', chatId: '9');
      expect(await isTakenFrom(deliver: other), isFalse);
      expect(await isTakenFrom(attachments: const [photo]), isFalse);
    });

    test('behind something of theirs that waits', () async {
      expect(
        await isTakenFrom(
          before: (engine, session) =>
              engine.submit(session, 'Look', by: _ana, deliver: _chat),
        ),
        isFalse,
      );
    });

    test('by a turn that asks for something or is being stopped', () async {
      expect(
        await isTakenFrom(
          before: (engine, session) async {
            unawaited(
              engine.interactions.askQuestions(
                engine.toolBox.contexts.single,
                const [ClarifyQuestion(id: 'q', text: 'Which?')],
              ),
            );
            await engine.until(
              () => engine.interactions.open(sessionId: session).isNotEmpty,
            );
          },
        ),
        isFalse,
      );
      expect(
        await isTakenFrom(
          before: (engine, session) async =>
              unawaited(engine.prompts.interrupt(session)),
        ),
        isFalse,
      );
    });
  });
}
