import 'dart:async';

import 'support/engine.dart';

/// A model whose answers wait until the test lets them go, by the text of the
/// last message.
final class _Gate {
  final Map<String, Completer<void>> _open = {};
  final List<String> started = [];

  ScriptedReply get reply => (request) async* {
    final last = request.messages.last.parts.whereType<TextPart>().last.text;
    final name = last.split('\n').last;
    started.add(name);
    await request.cancel.race((_open[name] = Completer<void>()).future);
    yield TextDelta('re: $name');
    yield LlmCompleted(
      message: LlmMessage.assistant('re: $name'),
      finish: LlmFinish.stop,
      usage: const LlmUsage(input: 1, output: 1, calls: 1),
      model: request.models.first,
    );
  };

  void open(String name) => _open[name]!.complete();
}

void main() {
  test('prompts of a session run in order, one at a time', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final session = await engine.newSession();
    for (final text in const ['1', '2', '3']) {
      await engine.submit(session.id, text);
    }
    await engine.settled();
    expect(gate.started, ['1']);
    for (final text in const ['1', '2', '3']) {
      await engine.until(() => gate.started.lastOrNull == text);
      gate.open(text);
    }
    await engine.until(() => engine.count<TurnCompleted>() == 3);
    expect(
      [for (final e in engine.events.whereType<TurnCompleted>()) e.generation],
      [1, 2, 3],
    );
  });

  test('two sessions run side by side without mixing', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final a = await engine.newSession();
    final b = await engine.newSession();
    final first = await engine.submit(a.id, 'A');
    final second = await engine.submit(b.id, 'B');
    await engine.until(() => gate.started.length == 2);
    gate.open('B');
    expect((await engine.turnEnd(second.id)).text, 're: B');
    gate.open('A');
    expect((await engine.turnEnd(first.id)).text, 're: A');
    expect(engine.transcript(a.id), ['user: A', 'assistant: re: A']);
    expect(engine.transcript(b.id), ['user: B', 'assistant: re: B']);
    for (final event in engine.events.whereType<TurnEvent>()) {
      expect(event.sessionId, event.admissionId == first.id ? a.id : b.id);
    }
  });

  test('three sessions at once, two on battery saver', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    for (final text in const ['1', '2', '3', '4']) {
      await engine.submit((await engine.newSession()).id, text);
    }
    await engine.settled();
    expect(gate.started, ['1', '2', '3']);
    engine.host.update(isLowPowerMode: true);
    gate.open('1');
    await engine.settled();
    expect(gate.started, ['1', '2', '3']); // Two still run.
    engine.host.update(isLowPowerMode: false);
    await engine.settled();
    expect(gate.started, ['1', '2', '3', '4']);
  });

  group('A phone that is too hot', () {
    late _Gate gate;
    late TestEngine engine;

    setUp(() {
      gate = _Gate();
      engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      engine.host.update(thermal: ThermalLevel.critical);
    });

    /// The conversation of a run, as the routines create it.
    Future<String> run({required bool isManual}) async {
      final session = await engine.newSession(
        source: SessionSource.cron,
        by: Principal.system,
      );
      final cron = engine.store.cron;
      final name = isManual ? 'by hand' : 'by itself';
      cron
        ..save(
          CronJob(
            id: name,
            agentId: 'default',
            name: name,
            prompt: name,
            schedule: const RunEvery(Duration(hours: 1)),
            createdAt: engine.clock.now(),
          ),
        )
        ..beginRun(
          id: name,
          jobId: name,
          requestId: name,
          scheduledFor: engine.clock.now(),
          now: engine.clock.now(),
          isManual: isManual,
        )
        ..setRunSession(name, session.id);
      await engine.submit(session.id, name, by: Principal.system);
      await engine.settled();
      return session.id;
    }

    test('lets routines wait, but nobody who asked for something', () async {
      final routine = await run(isManual: false);
      final chat = await engine.newSession();
      await engine.submit(chat.id, 'chat');
      await run(isManual: true);
      expect(gate.started, ['chat', 'by hand']);
      gate
        ..open('chat')
        ..open('by hand');
      await engine.settled();
      // Now somebody reads what the routine says and answers.
      final other = await engine.newSession(source: SessionSource.cron);
      await engine.submit(other.id, 'a person');
      await engine.settled();
      expect(gate.started, ['chat', 'by hand', 'a person']);

      engine.host.update(thermal: ThermalLevel.nominal);
      await engine.settled();
      expect(gate.started.last, 'by itself');
      expect(engine.prompts.isRunning(routine), isTrue);
    });

    test('says so to those it works for', () async {
      final chat = await engine.newSession();
      final admission = await engine.submit(chat.id, 'chat');
      await engine.settled();
      final said = engine.events.whereType<TurnStatusChanged>().single;
      expect(said.kind, 'overheated');
      expect(said.text, 'The phone is too hot');
      gate.open('chat');
      expect((await engine.turnEnd(admission.id)).text, 're: chat');
    });
  });

  group('A repeated submission', () {
    test('returns the first admission and runs once', () async {
      final engine = TestEngine();
      final session = await engine.newSession();
      final first = await engine.submit(session.id, 'Hi', submissionId: 's');
      final again = await engine.submit(session.id, 'Hi', submissionId: 's');
      expect(again.id, first.id);
      expect(again.wasDuplicate, isTrue);
      await engine.turnEnd(first.id);
      final late = await engine.submit(session.id, 'Hi', submissionId: 's');
      expect(late.outcome, AdmissionOutcome.completed);
      await engine.settled();
      expect(engine.llm.requests, hasLength(1));
    });

    test('with another text is refused', () async {
      final engine = TestEngine();
      final session = await engine.newSession();
      await engine.submit(session.id, 'Hi', submissionId: 's');
      await expectLater(
        engine.submit(session.id, 'Bye', submissionId: 's'),
        throwsA(
          isA<RuntimeRefusal>().having(
            (r) => r.reason,
            'reason',
            RefusalReason.admissionConflict,
          ),
        ),
      );
    });

    test('is recognised after the session was reset', () async {
      final engine = TestEngine();
      final session = await engine.newSession(key: 'telegram:7');
      final first = await engine.submit(session.id, 'Hi', submissionId: 's');
      await engine.turnEnd(first.id);
      await engine.settled();
      await engine.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'r',
          change: const ResetSession(),
        ),
        by: Principal.owner,
      );
      final again = await engine.submit(session.id, 'Hi', submissionId: 's');
      expect(again.id, first.id);
      await engine.settled();
      expect(engine.llm.requests, hasLength(1));
    });

    test('is recognised in every session it could have gone to', () async {
      final gate = _Gate();
      final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      final session = await engine.newSession(key: 'telegram:7');
      Future<String> reset(String sessionId) async {
        final receipt = await engine.sessions.mutate(
          SessionMutation(
            sessionId: sessionId,
            requestId: 'reset $sessionId',
            change: const ResetSession(),
          ),
          by: Principal.owner,
        );
        return receipt.targetSessionId!;
      }

      await engine.submit(session.id, '1');
      final waiting = await engine.submit(session.id, '2', submissionId: 's');
      await engine.until(() => gate.started.isNotEmpty);
      await engine.prompts.interrupt(session.id);
      // It moves on to the second session and is answered there.
      final second = await reset(session.id);
      await engine.until(() => gate.started.length == 2);
      gate.open('2');
      await engine.turnEnd(waiting.id);
      await engine.settled();
      final third = await reset(second);

      final again = await engine.submit(session.id, '2', submissionId: 's');
      await engine.settled();
      expect(again.id, waiting.id);
      expect(engine.transcript(third), isEmpty);
    });
  });

  test('no other agent answers for one that is gone', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final work = AgentProfile(
      id: 'work',
      name: 'Work',
      home: '/data/agents/work',
      workspace: '/data/agents/work/workspace',
      createdAt: DateTime.utc(2027),
    );
    engine.agents.agents.add(work);
    final session = await engine.sessions.create(
      const NewSession(requestId: 'r', agentId: 'work', title: 'Test'),
      by: Principal.owner,
    );
    await engine.submit(session.id, '1');
    final waiting = await engine.submit(session.id, '2');
    await engine.until(() => gate.started.isNotEmpty);
    engine.agents.agents.remove(work);
    gate.open('1');
    await engine.settled();
    expect(gate.started, ['1']);
    expect(engine.sessions.snapshot(session.id).queueHeld, isTrue);
    await expectLater(
      engine.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'compact',
          change: const CompactSession(),
        ),
        by: Principal.owner,
      ),
      throwsA(isA<RuntimeRefusal>()),
    );

    engine.agents.agents.add(work);
    await engine.prompts.resumeQueue(session.id);
    await engine.until(() => gate.started.length == 2);
    gate.open('2');
    expect((await engine.turnEnd(waiting.id)).text, 're: 2');
  });

  test('Stop holds the queue, and a new message lets it go', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final session = await engine.newSession();
    await engine.submit(session.id, '1');
    await engine.submit(session.id, '2');
    await engine.until(() => gate.started.isNotEmpty);
    await engine.prompts.interrupt(session.id);
    await engine.settled();
    expect(gate.started, ['1']);
    expect(engine.sessions.snapshot(session.id).queueHeld, isTrue);

    await engine.submit(session.id, '3');
    await engine.settled();
    expect(engine.sessions.snapshot(session.id).queueHeld, isFalse);
    expect(gate.started, ['1', '2']);
  });

  group('a prompt that was picked', () {
    test('runs next and stops the turn before it', () async {
      final gate = _Gate();
      final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      final session = await engine.newSession();
      final running = await engine.submit(session.id, '1');
      await engine.submit(session.id, '2');
      final third = await engine.submit(session.id, '3');
      final fourth = await engine.submit(session.id, '4');
      await engine.until(() => gate.started.isNotEmpty);
      await engine.prompts.sendNext(third.id);
      expect((await engine.turnEnd(running.id)).status, TurnStatus.interrupted);
      await engine.until(() => gate.started.length == 2);
      expect(gate.started, ['1', '3']);
      // Now it runs, and a second press does not stop it.
      final again = await engine.prompts.sendNext(third.id);
      expect(again.status, AdmissionStatus.started);
      expect(engine.prompts.isRunning(session.id), isTrue);

      gate.open('3');
      await engine.until(() => gate.started.length == 3);
      expect(gate.started.last, '2');
      gate.open('2');
      await engine.until(() => gate.started.length == 4);
      gate.open('4');
      await engine.turnEnd(fourth.id);
      await expectLater(
        engine.prompts.sendNext(third.id),
        throwsA(
          isA<RuntimeRefusal>().having(
            (refusal) => refusal.reason,
            'reason',
            RefusalReason.admissionStarted,
          ),
        ),
      );
    });

    test('goes before one that was picked earlier', () async {
      final gate = _Gate();
      final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      final session = await engine.newSession();
      await engine.submit(session.id, '1');
      final second = await engine.submit(session.id, '2');
      final third = await engine.submit(session.id, '3');
      await engine.until(() => gate.started.isNotEmpty);
      final first = engine.prompts.sendNext(second.id);
      await engine.prompts.sendNext(third.id);
      await first;
      await engine.until(() => gate.started.length == 2);
      gate.open('3');
      await engine.until(() => gate.started.length == 3);
      expect(gate.started, ['1', '3', '2']);
    });

    test('lets a held queue go', () async {
      final gate = _Gate();
      final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      final session = await engine.newSession();
      await engine.submit(session.id, '1');
      await engine.submit(session.id, '2');
      final third = await engine.submit(session.id, '3');
      await engine.until(() => gate.started.isNotEmpty);
      await engine.prompts.interrupt(session.id);
      await engine.prompts.sendNext(third.id);
      await engine.until(() => gate.started.length == 2);
      expect(gate.started, ['1', '3']);
      expect(engine.sessions.snapshot(session.id).queueHeld, isFalse);
    });
  });

  test('a held queue goes on when asked to', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final session = await engine.newSession();
    await engine.submit(session.id, '1');
    await engine.submit(session.id, '2');
    await engine.until(() => gate.started.isNotEmpty);
    await engine.prompts.interrupt(session.id);
    await engine.prompts.resumeQueue(session.id);
    await engine.until(() => gate.started.length == 2);
  });

  test('a held queue is let go when its last prompt is cancelled', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final session = await engine.newSession();
    await engine.submit(session.id, '1');
    final waiting = await engine.submit(session.id, '2');
    await engine.until(() => gate.started.isNotEmpty);
    await engine.prompts.interrupt(session.id);
    await engine.prompts.cancel(waiting.id);
    expect(engine.sessions.snapshot(session.id).queueHeld, isFalse);
  });

  test('Stop with an empty queue holds nothing', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final session = await engine.newSession();
    await engine.submit(session.id, '1');
    await engine.until(() => gate.started.isNotEmpty);
    await engine.prompts.interrupt(session.id);
    expect(engine.sessions.snapshot(session.id).queueHeld, isFalse);
  });

  test('"send now" stops the running turn and goes first', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final session = await engine.newSession();
    final running = await engine.submit(session.id, '1');
    await engine.submit(session.id, '2');
    await engine.until(() => gate.started.isNotEmpty);
    await engine.submit(session.id, 'now', interruptAdmissionId: running.id);
    await engine.until(() => gate.started.length == 2);
    expect(gate.started, ['1', 'now']);
    expect((await engine.turnEnd(running.id)).status, TurnStatus.interrupted);
    expect(engine.sessions.snapshot(session.id).queueHeld, isFalse);
  });

  test('"send now" for a turn that is over stops nothing', () async {
    final gate = _Gate();
    final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
    final session = await engine.newSession();
    final old = await engine.submit(session.id, '1');
    await engine.until(() => gate.started.isNotEmpty);
    gate.open('1');
    await engine.turnEnd(old.id);
    final running = await engine.submit(session.id, '2');
    await engine.until(() => gate.started.length == 2);
    await engine.submit(session.id, '3', interruptAdmissionId: old.id);
    await engine.settled();
    gate.open('2');
    expect((await engine.turnEnd(running.id)).status, TurnStatus.complete);
  });

  group('A queued prompt', () {
    test('can be cancelled, twice', () async {
      final gate = _Gate();
      final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      final session = await engine.newSession();
      await engine.submit(session.id, '1');
      final waiting = await engine.submit(session.id, '2');
      await engine.until(() => gate.started.isNotEmpty);
      final cancelled = await engine.prompts.cancel(waiting.id);
      expect(cancelled.outcome, AdmissionOutcome.cancelled);
      final again = await engine.prompts.cancel(waiting.id);
      expect(again.outcome, AdmissionOutcome.cancelled);
      gate.open('1');
      await engine.settled();
      expect(gate.started, ['1']);
    });

    test('that has started cannot', () async {
      final gate = _Gate();
      final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      final session = await engine.newSession();
      final running = await engine.submit(session.id, '1');
      await engine.until(() => gate.started.isNotEmpty);
      await expectLater(
        engine.prompts.cancel(running.id),
        throwsA(
          isA<RuntimeRefusal>().having(
            (r) => r.reason,
            'reason',
            RefusalReason.admissionStarted,
          ),
        ),
      );
    });
  });

  test('an empty prompt is refused', () async {
    final engine = TestEngine();
    final session = await engine.newSession();
    await expectLater(
      engine.submit(session.id, ' \n'),
      throwsA(isA<RuntimeRefusal>()),
    );
  });

  test('a prompt for an unknown session is refused', () async {
    await expectLater(
      TestEngine().submit('nope', 'Hi'),
      throwsA(
        isA<RuntimeRefusal>().having(
          (r) => r.reason,
          'reason',
          RefusalReason.notFound,
        ),
      ),
    );
  });

  group('Closing', () {
    test('lets a turn finish within its grace', () async {
      final gate = _Gate();
      final engine = TestEngine(llm: FakeLlm(fallback: gate.reply));
      final session = await engine.newSession();
      final running = await engine.submit(session.id, '1');
      await engine.until(() => gate.started.isNotEmpty);
      final stopped = engine.prompts.stop(const Duration(seconds: 5));
      final late = await engine.submit(session.id, '2');
      gate.open('1');
      await stopped;
      expect((await engine.turnEnd(running.id)).status, TurnStatus.complete);
      expect(engine.prompts.find(late.id)!.status, AdmissionStatus.queued);
      expect(gate.started, ['1']);
      expect(engine.kernel.phase, RuntimePhase.stopped);
      await expectLater(
        engine.submit(session.id, '3'),
        throwsA(
          isA<RuntimeRefusal>().having(
            (r) => r.reason,
            'reason',
            RefusalReason.runtimeDraining,
          ),
        ),
      );
    });

    test('stops what takes longer and offers to go on', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.hang(partial: 'Half')]),
      );
      final session = await engine.newSession();
      final running = await engine.submit(session.id, '1');
      await engine.until(() => engine.count<TextStreamed>() == 1);
      await engine.prompts.stop(Duration.zero);
      final end = await engine.turnEnd(running.id);
      expect(end.status, TurnStatus.interrupted);
      expect(engine.transcript(session.id), [
        'user: 1',
        'assistant: Half',
        'failed_turn: The app was closed.',
      ]);
      expect(engine.host.leases.held, isEmpty);
    });
  });

  test('a finished turn is not reported to a user who is looking', () async {
    final engine = TestEngine(
      llm: FakeLlm(fallback: FakeLlm.say('**Done**, all of it.')),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    expect(engine.host.notifier.history, isEmpty);

    engine.host.update(isForeground: false);
    await engine.ask(session.id, 'Again');
    final notice = engine.host.notifier.visible.values.single;
    expect(notice.kind, NoticeKind.reply);
    expect(notice.sessionId, session.id);
    expect(notice.title, 'Nova');

    // Reading the session takes the notice away.
    await engine.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'read',
        change: const ChangeListing(isUnread: false),
      ),
      by: Principal.owner,
    );
    expect(engine.host.notifier.visible, isEmpty);
  });
}
