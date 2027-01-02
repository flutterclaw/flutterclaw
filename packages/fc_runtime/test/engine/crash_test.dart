import 'dart:async';

import 'package:fc_runtime/src/engine/texts.dart';

import 'support/engine.dart';

const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);

const String _tryAgain =
    'Something went wrong and I could not answer. Try again in a moment.';

/// A turn with everything in it: text, tools with and without effects, a cut
/// connection, an answer.
List<ScriptedReply> _script() => [
  FakeLlm.callTools(const [
    ToolCallPart(id: 'a', name: 'read', argumentsJson: '{"n":1}'),
    ToolCallPart(id: 'b', name: 'send', argumentsJson: '{"to":"Ben"}'),
    ToolCallPart(id: 'c', name: 'read', argumentsJson: '{"n":2}'),
  ], text: 'On it.'),
  FakeLlm.fail(LlmFailure.network, partial: 'It is '),
  FakeLlm.say('done.'),
];

/// Continues the script from what the history already contains, as a model
/// would.
ScriptedReply _model() => (request) {
  final script = _script();
  final results = request.messages.where((m) => m.role == LlmRole.tool).length;
  if (results == 0) return script[0](request);
  final hasBegun = request.messages.last.parts.whereType<TextPart>().any(
    (part) => part.text.contains('cut off'),
  );
  return hasBegun ? script[2](request) : script[1](request);
};

void main() {
  test('killed at any moment, a turn ends well and no message is sent '
      'twice', () async {
    final home = newHome();
    final sent = <String>[];
    void Function()? onSend;
    FakeTool send(List<String> log) => FakeTool(
      'send',
      risk: ToolRisk.outbound,
      handler: (arguments, _) async {
        onSend?.call();
        log.add('${arguments['to']}');
        onSend?.call();
        await Future<void>.delayed(Duration.zero);
        return const ToolResult(text: 'Sent.');
      },
    );
    final first = TestEngine(
      home: home,
      tools: [FakeTool('read', isParallelSafe: true), send(sent)],
      llm: FakeLlm(fallback: _model()),
    );
    final session = await first.newSession(source: 'telegram');
    final images = <({String home, bool wasSent, bool isSending})>[];
    void capture({bool isSending = false}) => images.add((
      home: crashImage(home, 'image${images.length}'),
      wasSent: sent.isNotEmpty,
      isSending: isSending,
    ));
    first.kernel.events.stream.listen((_) => capture());
    onSend = () => capture(isSending: true);
    const target = DeliveryTarget(channel: 'telegram', chatId: '7');
    final admission = await first.submit(
      session.id,
      'Tell Ben',
      by: _ana,
      deliver: target,
    );
    final end = await first.turnEnd(admission.id);
    expect(end.text, 'It is done.');
    await first.close();
    onSend = null;
    expect(images.length, greaterThan(10));

    var undecided = 0;
    for (final image in images) {
      final sentAgain = <String>[];
      final second = TestEngine(
        home: image.home,
        tools: [FakeTool('read', isParallelSafe: true), send(sentAgain)],
        llm: FakeLlm(fallback: _model()),
        seed: 2,
      );
      await second.settled();
      var state = second.prompts.find(admission.id)!;
      final isUndecided = state.status == AdmissionStatus.unknown;
      expect(isUndecided, image.isSending);
      if (isUndecided) {
        undecided++;
        expect(second.llm.requests, isEmpty);
        state = await second.prompts.resolveUnknown(admission.id, retry: true);
      }
      await second.until(
        () =>
            second.prompts.find(admission.id)!.status ==
            AdmissionStatus.terminal,
      );
      await second.settled();
      expect(
        second.prompts.find(admission.id)!.outcome,
        AdmissionOutcome.completed,
      );
      expect(
        (image.wasSent ? 1 : 0) + sentAgain.length,
        // Nobody can tell whether it had been sent, so it is not sent again.
        isUndecided ? (image.wasSent ? 1 : 0) : 1,
        reason: 'Sent twice or never',
      );
      final lines = second.transcript(session.id);
      expect(lines.first, 'user: Tell Ben');
      expect(lines.last, 'assistant: It is done.');
      expect(lines.where((line) => line.startsWith('user')), hasLength(1));
      expect(lines.where((line) => line == 'assistant: On it.'), hasLength(1));
      expect(second.messagesToSend, [
        // Ana heard that she waits in vain, before the owner decided.
        if (isUndecided) _tryAgain,
        'It is done.',
      ]);
      expect(second.host.leases.held, isEmpty);
      for (final request in second.llm.requests) {
        expectValid(request.messages);
      }
      for (final context in second.toolBox.contexts) {
        expect(context.principal.id, _ana.id);
        expect(context.principal.surface, Surface.directMessage);
        expect(context.principal.label, 'Ana');
      }
      await second.close();
    }
    expect(undecided, 2);
  });

  Future<TestEngine> killedWhile(
    String home, {
    required FakeTool tool,
    ManualClock? clock,
  }) async {
    final engine = TestEngine(
      home: home,
      tools: [tool],
      clock: clock,
      llm: FakeLlm(replies: [FakeLlm.callTool(tool.name, {})]),
    );
    final session = await engine.newSession();
    await engine.submit(session.id, 'Go', submissionId: 'go');
    await engine.until(() => engine.toolBox.contexts.isNotEmpty);
    return engine;
  }

  FakeTool stuck(String name, ToolRisk risk) => FakeTool(
    name,
    risk: risk,
    handler: (_, _) => Completer<ToolResult>().future,
  );

  test('a prompt that is wanted again runs, though the user had pressed '
      'Stop', () async {
    final home = newHome();
    final first = await killedWhile(
      home,
      tool: stuck('send', ToolRisk.outbound),
    );
    final sessionId = first.sessions
        .list(const SessionQuery())
        .sessions
        .single
        .id;
    await first.submit(sessionId, 'And then this');
    // Stop holds the queue at once, and the end of the app comes before that of
    // the turn.
    unawaited(first.prompts.interrupt(sessionId));
    final second = TestEngine(
      home: crashImage(home, 'stopped'),
      tools: [FakeTool('send', risk: ToolRisk.outbound)],
      llm: FakeLlm(fallback: FakeLlm.say('I checked, it went out.')),
    );
    await second.settled();
    expect(second.prompts.isQueueHeld(sessionId), isTrue);
    final [admission, behind] = second.store.admissions.open(sessionId);
    expect(admission.status, AdmissionStatus.unknown);
    await second.prompts.resolveUnknown(admission.id, retry: true);
    for (final id in [admission.id, behind.id]) {
      expect((await second.turnEnd(id)).status, TurnStatus.complete);
    }
  });

  group('A tool with effects that was running', () {
    late TestEngine second;
    late Admission admission;
    late String sessionId;

    setUp(() async {
      final home = newHome();
      final first = await killedWhile(
        home,
        tool: stuck('send', ToolRisk.outbound),
      );
      sessionId = first.sessions.list(const SessionQuery()).sessions.single.id;
      second = TestEngine(
        home: crashImage(home, 'image'),
        tools: [FakeTool('send', risk: ToolRisk.outbound)],
        llm: FakeLlm(fallback: FakeLlm.say('I checked, it went out.')),
      );
      await second.settled();
      admission = second.store.admissions.open(sessionId).single;
    });

    test('leaves the decision to the user', () async {
      expect(admission.status, AdmissionStatus.unknown);
      expect(second.llm.requests, isEmpty);
    });

    test('does not keep the user from going on, and can be taken up '
        'later', () async {
      final next = await second.ask(sessionId, 'Something else');
      expect(next.status, TurnStatus.complete);
      expectValid(second.llm.requests.last.messages);
      await second.prompts.resolveUnknown(admission.id, retry: true);
      final end = await second.turnEnd(admission.id);
      expect(end.status, TurnStatus.complete);
      expectValid(second.llm.requests.last.messages);
      expect(second.lastMessages.last, 'user: ${Nudge.returnTo('Go')}');
    });

    test('is never run again when the user goes on', () async {
      await second.prompts.resolveUnknown(admission.id, retry: true);
      final end = await second.turnEnd(admission.id);
      expect(end.status, TurnStatus.complete);
      expect(second.toolBox.contexts, isEmpty);
      expect(second.lastMessages.last, contains('send'));
      expect(second.lastMessages.last, startsWith('tool: '));
      // A second click changes nothing.
      final again = await second.prompts.resolveUnknown(
        admission.id,
        retry: false,
      );
      expect(again.outcome, AdmissionOutcome.completed);
    });

    test('is explained to the model when the user leaves it', () async {
      final left = await second.prompts.resolveUnknown(
        admission.id,
        retry: false,
      );
      expect(left.outcome, AdmissionOutcome.interrupted);
      expect(second.llm.requests, isEmpty);
      await second.ask(sessionId, 'What happened?');
      expectValid(second.llm.requests.last.messages);
      expect(
        second.lastMessages.reversed.skip(1).first,
        'user: ${Nudge.stopped}',
      );
    });

    test('is named to the model when others came after it', () async {
      await second.ask(sessionId, 'Something else');
      await second.prompts.resolveUnknown(admission.id, retry: false);
      await second.ask(sessionId, 'What happened?');
      expectValid(second.llm.requests.last.messages);
      expect(
        second.lastMessages.reversed.skip(1).first,
        'user: ${Nudge.stoppedEarlier('Go')}',
      );
    });
  });

  test(
    'a turn that keeps killing the app is given up after two attempts',
    () async {
      var home = newHome();
      var engine = await killedWhile(home, tool: stuck('read', ToolRisk.read));
      final sessionId = engine.sessions
          .list(const SessionQuery())
          .sessions
          .single
          .id;
      for (var i = 0; i < 2; i++) {
        home = crashImage(home, 'image$i');
        engine = TestEngine(
          home: home,
          tools: [stuck('read', ToolRisk.read)],
          llm: FakeLlm(),
        );
        await engine.until(() => engine.toolBox.contexts.isNotEmpty);
      }
      engine = TestEngine(
        home: crashImage(home, 'image2'),
        tools: [stuck('read', ToolRisk.read)],
      );
      await engine.settled();
      expect(engine.toolBox.contexts, isEmpty);
      expect(engine.store.admissions.open(sessionId), isEmpty);
      expect(engine.transcript(sessionId).last, startsWith('failed_turn: '));
      await engine.ask(sessionId, 'Continue');
      expectValid(engine.llm.requests.last.messages);
    },
  );

  test('a system kill while suspended does not count as an attempt', () async {
    final home = newHome();
    final first = await killedWhile(home, tool: stuck('read', ToolRisk.read));
    first.host
      ..update(isForeground: false)
      ..leases.isRefusing = true
      ..leases.expireAll();
    final sessionId = first.sessions
        .list(const SessionQuery())
        .sessions
        .single
        .id;
    // The tool holds no lease of its own; the mark is what counts.
    await first.settled();
    final id = first.store.admissions.open(sessionId).single.id;
    expect(first.store.admissions.isSuspended(id), isTrue);
    final second = TestEngine(home: crashImage(home, 'image'));
    expect(second.store.admissions.resumesOf(id), 0);
  });

  test('an old turn is not continued', () async {
    final home = newHome();
    final first = await killedWhile(home, tool: stuck('read', ToolRisk.read));
    final sessionId = first.sessions
        .list(const SessionQuery())
        .sessions
        .single
        .id;
    final second = TestEngine(
      home: crashImage(home, 'image'),
      clock: ManualClock()..advance(const Duration(hours: 2)),
    );
    await second.settled();
    expect(second.llm.requests, isEmpty);
    expect(second.transcript(sessionId).last, startsWith('failed_turn: '));
  });

  group('Who wrote in a messenger', () {
    const owner = Principal(
      id: 'whatsapp:self',
      surface: Surface.directMessage,
      label: 'Eva',
      canApprove: true,
    );
    const group = Principal(id: 'telegram:9', surface: Surface.group);

    /// Ends the process while [tool] runs, and starts it again [later].
    Future<(TestEngine, String)> killed({
      required FakeTool tool,
      required Principal by,
      Duration later = Duration.zero,
    }) async {
      final home = newHome();
      final first = TestEngine(
        home: home,
        tools: [tool],
        llm: FakeLlm(replies: [FakeLlm.callTool(tool.name, {})]),
      );
      final session = await first.newSession(source: 'telegram');
      final admission = await first.submit(
        session.id,
        'Go',
        by: by,
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      );
      await first.until(() => first.toolBox.contexts.isNotEmpty);
      final second = TestEngine(
        home: crashImage(home, 'image'),
        clock: ManualClock()..advance(later),
      );
      await second.settled();
      return (second, admission.id);
    }

    test('hears that there is no answer when nobody knows what a tool '
        'did', () async {
      for (final (by, words) in [
        (_ana, _tryAgain),
        (owner, 'The app was closed before the answer was complete.'),
      ]) {
        final (engine, id) = await killed(
          tool: stuck('send', ToolRisk.outbound),
          by: by,
        );
        expect(engine.prompts.find(id)!.status, AdmissionStatus.unknown);
        expect(engine.messagesToSend, [words]);
      }
    });

    test('is still answered when the phone was off for a night', () async {
      final (engine, id) = await killed(
        tool: stuck('read', ToolRisk.read),
        by: _ana,
        later: const Duration(hours: 9),
      );
      expect((await engine.turnEnd(id)).status, TurnStatus.complete);
      expect(engine.messagesToSend, hasLength(1));
      expect(engine.messagesToSend, isNot([_tryAgain]));
    });

    test('hears that there is no answer after more than a day', () async {
      final (engine, id) = await killed(
        tool: stuck('read', ToolRisk.read),
        by: _ana,
        later: const Duration(hours: 30),
      );
      expect(engine.llm.requests, isEmpty);
      expect(engine.prompts.find(id)!.outcome, AdmissionOutcome.interrupted);
      expect(engine.messagesToSend, [_tryAgain]);
    });

    test('is not disturbed in a group', () async {
      final (engine, _) = await killed(
        tool: stuck('read', ToolRisk.read),
        by: group,
        later: const Duration(hours: 9),
      );
      expect(engine.llm.requests, isEmpty);
      expect(engine.messagesToSend, isEmpty);
    });
  });

  test('what was shown before the crash is shown to a new client', () async {
    final home = newHome();
    final first = TestEngine(
      home: home,
      llm: FakeLlm(
        replies: [
          FakeLlm.fail(LlmFailure.network, partial: 'Once upon '),
          FakeLlm.hang(),
        ],
      ),
    );
    final session = await first.newSession();
    final admission = await first.submit(session.id, 'A story');
    await first.until(() => first.llm.requests.length == 2);
    final second = TestEngine(
      home: crashImage(home, 'image'),
      llm: FakeLlm(replies: [FakeLlm.say('a time.')]),
    );
    final end = await second.turnEnd(admission.id);
    expect(end.text, 'Once upon a time.');
    expect(
      [for (final e in second.events.whereType<TextStreamed>()) e.text].join(),
      'Once upon a time.',
    );
    expect(second.transcript(session.id), [
      'user: A story',
      'assistant: Once upon a time.',
    ]);
  });

  test('notes sent before the crash are read after it', () async {
    final home = newHome();
    final first = await killedWhile(home, tool: stuck('read', ToolRisk.read));
    final sessionId = first.sessions
        .list(const SessionQuery())
        .sessions
        .single
        .id;
    await first.prompts.steer(sessionId, 'In blue', by: Principal.owner);
    final second = TestEngine(
      home: crashImage(home, 'image'),
      tools: [FakeTool('read')],
    );
    await second.until(() => second.count<TurnCompleted>() == 1);
    expect(second.lastMessages.last, contains('In blue'));
    // Whoever counts the steps of the turn goes on where it was.
    expect(second.events.whereType<TurnStarted>().single.modelCalls, 1);
  });

  test('a turn that cannot be taken up on a full phone goes on after the next '
      'start', () async {
    final home = newHome();
    final first = await killedWhile(home, tool: stuck('read', ToolRisk.read));
    final sessionId = first.sessions
        .list(const SessionQuery())
        .sessions
        .single
        .id;
    final second = TestEngine(
      home: crashImage(home, 'image'),
      tools: [FakeTool('read')],
      isStarted: false,
    );
    second.store.execute(
      'CREATE TRIGGER full BEFORE UPDATE OF status ON session_admissions '
      "WHEN new.status = 'queued' BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    expect(second.prompts.start, throwsA(isA<Exception>()));
    second.store.execute('DROP TRIGGER full');

    second.prompts.start();
    await second.settled();
    expect(second.transcript(sessionId).last, 'assistant: ok');
  });

  test('a conversation that cannot be read does not keep the app from '
      'starting', () async {
    final home = newHome();
    final engine = TestEngine(
      home: home,
      llm: FakeLlm(replies: [FakeLlm.say('Hi.'), FakeLlm.hang()]),
    );
    final other = await engine.newSession();
    await engine.ask(other.id, 'Hello');
    final broken = await engine.newSession();
    final admission = await engine.submit(broken.id, 'Go');
    await engine.until(() => engine.llm.requests.length == 2);
    engine.store.execute(
      "UPDATE messages SET media = '{' WHERE session_id = '${broken.id}'",
    );

    final next = TestEngine(
      home: crashImage(home, 'killed'),
      seed: 2,
      clock: ManualClock()..advance(const Duration(hours: 2)),
    );
    expect(next.prompts.find(admission.id)!.outcome, AdmissionOutcome.failed);
    expect((await next.ask(other.id, 'Still there?')).text, isNotEmpty);
  });
}
