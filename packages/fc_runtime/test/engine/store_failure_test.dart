import 'package:fc_runtime/src/kernel/ports.dart';
import 'package:logging/logging.dart';

import 'support/engine.dart';

/// What happens when the database cannot be written, for example because the
/// phone is full.
void main() {
  /// Makes every statement of the kind [on] fail, until [works].
  void fail(TestEngine engine, String on, {String condition = 'TRUE'}) =>
      engine.store.execute(
        'CREATE TRIGGER full BEFORE $on WHEN $condition '
        "BEGIN SELECT RAISE(ABORT, 'full'); END",
      );
  void works(TestEngine engine) => engine.store.execute('DROP TRIGGER full');

  const settling = 'UPDATE OF status ON session_admissions';
  const isSettled = "new.status = 'terminal'";

  test('a turn whose end cannot be stored ends, and is settled '
      'later', () async {
    final engine = TestEngine();
    final session = await engine.newSession();
    fail(engine, settling, condition: isSettled);
    final end = await engine.ask(session.id, 'Go');
    expect(end.status, TurnStatus.error);
    expect(engine.sessions.snapshot(session.id).pending, hasLength(1));

    works(engine);
    engine.prompts.poke();
    await engine.settled();
    expect(engine.prompts.find(end.admissionId)!.status.name, 'terminal');
    final last = engine.events.whereType<SessionStateChanged>().last;
    expect(last.pending, isEmpty, reason: 'clients must hear about it');
    expect((await engine.ask(session.id, 'Again')).status, TurnStatus.complete);
  });

  for (final (what, reply) in [
    ('stopped', FakeLlm.hang(partial: 'Half')),
    ('failed', FakeLlm.fail(LlmFailure.billing, partial: 'Half')),
    ('complete', FakeLlm.say('Whole')),
  ]) {
    test('the end of a $what turn does not name a reply that could not be '
        'stored', () async {
      final engine = TestEngine(llm: FakeLlm(replies: [reply]));
      final session = await engine.newSession();
      fail(engine, settling, condition: isSettled);
      final admission = await engine.submit(session.id, 'Go');
      if (what == 'stopped') {
        await engine.until(() => engine.count<TextStreamed>() > 0);
        await engine.prompts.interrupt(session.id);
      }
      final end = await engine.turnEnd(admission.id);
      expect(end.text, isNotEmpty);
      expect(end.replyMessageId, isNull);
      expect(end.messageIds, [end.userMessageId]);
    });
  }

  test('a phone that gets full during a turn is named as the reason', () async {
    late final TestEngine engine;
    engine = TestEngine(
      tools: [
        FakeTool(
          'read',
          isParallelSafe: true,
          handler: (_, _) async {
            // As big as it is, and not a page more.
            engine.store.execute('PRAGMA max_page_count = 1');
            return ToolResult(text: 'x' * 100000);
          },
        ),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTools(const [
            ToolCallPart(id: 'a', name: 'read', argumentsJson: '{}'),
          ]),
        ],
      ),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Go');
    expect(end.status, TurnStatus.error);
    expect(
      modelTrouble(end.failure!, engine.kernel.say),
      'The phone is full. Delete something you do not need, then try again.',
    );
  });

  test('a deleted conversation does not keep the others from being '
      'settled', () async {
    final engine = TestEngine();
    final gone = await engine.newSession();
    final other = await engine.newSession();
    fail(engine, settling, condition: isSettled);
    await engine.ask(gone.id, 'Go');
    final end = await engine.ask(other.id, 'Go');
    await engine.sessions.mutate(
      SessionMutation(
        sessionId: gone.id,
        requestId: 'delete',
        change: const DeleteSession(),
      ),
      by: Principal.owner,
    );
    works(engine);
    engine.prompts.poke();
    await engine.settled();
    expect(
      engine.prompts.find(end.admissionId)!.status,
      AdmissionStatus.terminal,
    );
  });

  test('what could not be settled is settled at the end', () async {
    final home = newHome();
    final engine = TestEngine(home: home);
    final session = await engine.newSession();
    fail(engine, settling, condition: isSettled);
    final end = await engine.ask(session.id, 'Go');
    works(engine);
    await engine.close();
    final next = TestEngine(home: home, seed: 2);
    await next.settled();
    expect(next.prompts.find(end.admissionId)!.outcome, isNotNull);
    expect(next.llm.requests, isEmpty);
  });

  test('nothing of a turn is announced after its end', () async {
    final slow = FakeTool(
      'slow',
      isParallelSafe: true,
      handler: (_, context) async {
        await context.cancel.whenCancelled;
        throw CancelledException(context.cancel.reason);
      },
    );
    final engine = TestEngine(
      tools: [
        slow,
        FakeTool(
          'bad',
          isParallelSafe: true,
          handler: (_, _) async => const ToolResult(text: 'BAD'),
        ),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTools(const [
            ToolCallPart(id: 'a', name: 'slow', argumentsJson: '{}'),
            ToolCallPart(id: 'b', name: 'bad', argumentsJson: '{}'),
          ]),
        ],
      ),
    );
    final session = await engine.newSession();
    fail(engine, 'INSERT ON messages', condition: "new.content = 'BAD'");
    final end = await engine.ask(session.id, 'Go');
    expect(end.status, TurnStatus.error);
    expect(engine.events.whereType<TurnEvent>().last, same(end));
    expect(engine.transcript(session.id).last, startsWith('failed_turn: '));
    works(engine);
    await engine.ask(session.id, 'Again');
    expectValid(engine.llm.requests.last.messages);
  });

  group('a subagent', () {
    Future<void> spawn(TestEngine engine, String sessionId) =>
        engine.subagents.spawn(
          const [SubagentTask(goal: 'Find it')],
          ToolContext(
            agentId: 'default',
            sessionId: sessionId,
            turnId: 'turn',
            principal: Principal.owner,
            workspace: '/data/agents/default/workspace',
            cancel: CancelToken(),
          ),
        );

    for (final (what, on, condition) in [
      ('closed', 'UPDATE ON subagents', "new.status = 'completed'"),
      ('handed over', 'INSERT ON session_admissions', 'TRUE'),
    ]) {
      test('that cannot be $what is so by the next start', () async {
        final home = newHome();
        final engine = TestEngine(home: home);
        final session = await engine.newSession();
        await spawn(engine, session.id);
        fail(engine, on, condition: condition);
        await engine.until(() => engine.count<TurnCompleted>() == 1);
        await engine.settled();
        works(engine);
        await engine.close();
        final next = TestEngine(home: home, seed: 2);
        await next.settled();
        expect(next.subagents.of(session.id).single.status, 'completed');
        expect(next.count<TurnCompleted>(), 1, reason: 'the report');
      });

      test('that cannot be $what is so as soon as something else '
          'happens', () async {
        final engine = TestEngine();
        final session = await engine.newSession();
        final other = await engine.newSession();
        await spawn(engine, session.id);
        fail(engine, on, condition: condition);
        await engine.until(() => engine.count<TurnCompleted>() == 1);
        await engine.settled();
        works(engine);
        await engine.ask(other.id, 'Hello');
        await engine.until(() => engine.count<TurnCompleted>() == 3);
        expect(engine.subagents.of(session.id).single.status, 'completed');
        expect(engine.lastMessages.last, contains('A subagent you started'));
        await engine.ask(other.id, 'Hello again');
        expect(engine.count<TurnCompleted>(), 4, reason: 'reported twice');
      });
    }

    test('is not offered again and again to an agent that is gone', () async {
      final refused = <LogRecord>[];
      final subscription = Logger.root.onRecord
          .where((record) => record.message.startsWith('Nobody takes'))
          .listen(refused.add);
      addTearDown(subscription.cancel);
      final engine = TestEngine(llm: FakeLlm(fallback: FakeLlm.hang()));
      final session = await engine.newSession();
      await spawn(engine, session.id);
      await engine.until(() => engine.llm.requests.isNotEmpty);
      engine.agents.agents[0] = AgentProfile(
        id: 'other',
        name: 'Other',
        home: '/data/agents/other',
        workspace: '/data/agents/other/workspace',
        createdAt: engine.kernel.now,
      );
      final [child] = engine.subagents.of(session.id);
      await engine.prompts.interrupt(child.sessionId);
      for (var i = 0; i < 3; i++) {
        engine.prompts.announce(session.id);
        await engine.settled();
      }
      expect(refused, hasLength(1));
    });

    test('stops, also when nothing can be stored', () async {
      final engine = TestEngine(llm: FakeLlm(fallback: FakeLlm.hang()));
      final session = await engine.newSession();
      await spawn(engine, session.id);
      await engine.until(() => engine.llm.requests.isNotEmpty);
      fail(engine, 'UPDATE ON subagents');
      engine.subagents.stopAllOf('turn');
      final end = await engine.kernel.events.stream
          .where((event) => event is TurnCompleted)
          .cast<TurnCompleted>()
          .first;
      expect(end.status, TurnStatus.interrupted);
    });
  });

  test('work stops when its permission ends, also when that cannot be '
      'stored', () async {
    final engine = TestEngine(
      llm: FakeLlm(replies: [FakeLlm.hang()], fallback: FakeLlm.say('Done.')),
    );
    final session = await engine.newSession();
    final admission = await engine.submit(session.id, 'Go');
    await engine.until(() => engine.llm.requests.isNotEmpty);
    fail(engine, 'UPDATE OF suspended ON session_admissions');
    engine.host.leases.expireAll();
    final end = await engine.turnEnd(admission.id);
    expect(end.status, TurnStatus.complete);
    expect(engine.llm.requests, hasLength(2));
  });

  test('Stop works when nothing can be stored, and what waits does not '
      'start', () async {
    final engine = TestEngine(
      llm: FakeLlm(replies: [FakeLlm.hang()], fallback: FakeLlm.say('Done.')),
    );
    final session = await engine.newSession();
    final running = await engine.submit(session.id, 'Go');
    final waiting = await engine.submit(session.id, 'Then this');
    await engine.until(() => engine.llm.requests.isNotEmpty);
    fail(engine, 'UPDATE ON sessions');
    await engine.prompts.interrupt(session.id);
    works(engine);
    engine.prompts.poke();
    await engine.settled();
    expect(
      engine.prompts.find(running.id)!.outcome,
      AdmissionOutcome.interrupted,
    );
    expect(engine.llm.requests, hasLength(1));

    await engine.prompts.resumeQueue(session.id);
    expect((await engine.turnEnd(waiting.id)).status, TurnStatus.complete);
  });

  test('a prompt is cancelled completely or not at all', () async {
    final engine = TestEngine(llm: FakeLlm(replies: [FakeLlm.hang()]));
    final session = await engine.newSession();
    await engine.submit(session.id, 'Go');
    final waiting = await engine.submit(session.id, 'Then this');
    await engine.until(() => engine.llm.requests.isNotEmpty);
    await engine.prompts.interrupt(session.id);
    fail(engine, 'UPDATE OF queue_held ON sessions');
    await expectLater(
      engine.prompts.cancel(waiting.id),
      throwsA(isA<Exception>()),
    );
    expect(engine.prompts.find(waiting.id)!.status, AdmissionStatus.queued);
    works(engine);
    await engine.prompts.cancel(waiting.id);
    final last = engine.events.whereType<SessionStateChanged>().last;
    expect(last.pending, isEmpty);
    expect(last.queueHeld, isFalse);
  });

  test('the log does not repeat what the user wrote', () async {
    final logged = <String>[];
    final subscription = Logger.root.onRecord.listen(
      (record) => logged.add('${record.message} ${record.error}'),
    );
    addTearDown(subscription.cancel);
    final engine = TestEngine(
      llm: FakeLlm(fallback: FakeLlm.say('The code is 4711.')),
    );
    final session = await engine.newSession();
    fail(engine, 'INSERT ON messages', condition: "new.role = 'assistant'");
    await engine.ask(session.id, 'My secret plan');
    expect(logged, isNotEmpty);
    expect(logged.join(), isNot(contains('4711')));
    expect(logged.join(), isNot(contains('secret plan')));
  });
}
