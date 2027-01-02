import 'dart:async';

import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);
const Principal _group = Principal(
  id: 'telegram:-9',
  surface: Surface.group,
  label: 'Somebody',
);

Matcher _refused(RefusalReason reason) =>
    throwsA(isA<RuntimeRefusal>().having((r) => r.reason, 'reason', reason));

/// An engine whose model wants to read the contacts once.
TestEngine _asking(FakeTool tool) => TestEngine(
  tools: [tool],
  llm: FakeLlm(
    replies: [FakeLlm.callTool('contacts', {}), FakeLlm.say('Done.')],
  ),
);

FakeTool _contacts() => FakeTool('contacts', risk: ToolRisk.readPrivate);

Future<ApprovalPrompt> _open(
  TestEngine engine, {
  Principal by = Principal.owner,
  SessionRecord? session,
}) async {
  final target = session ?? await engine.newSession();
  await engine.submit(target.id, 'Who is Ben?', by: by);
  await engine.until(() => engine.interactions.open().isNotEmpty);
  return engine.interactions.open().single as ApprovalPrompt;
}

void main() {
  test('an answer given while the prompt is announced ends all waiting', () {
    final timers = <Timer>[];
    return runZoned(
      () async {
        final engine = _asking(_contacts());
        engine.kernel.events.stream.listen((event) {
          if (event is! PromptOpened) return;
          engine.interactions
              .approve(
                event.prompt.id,
                ApprovalChoice.once,
                by: Principal.owner,
              )
              .ignore();
        });
        final session = await engine.newSession();
        final end = await engine.ask(session.id, 'Who is Ben?');
        expect(end.text, 'Done.');
        expect(engine.interactions.open(), isEmpty);
        expect(engine.host.notifier.history, isEmpty);
        expect(timers, hasLength(1));
        expect(timers.single.isActive, isFalse);
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (_, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          if (duration == const Duration(minutes: 5)) timers.add(timer);
          return timer;
        },
      ),
    );
  });

  group('An approval', () {
    test('lets the tool run once it is given', () async {
      final tool = _contacts();
      final engine = _asking(tool);
      final prompt = await _open(engine);
      expect(tool.calls, isEmpty);
      expect(prompt.choices.first, ApprovalChoice.once);
      expect(prompt.choices, contains(ApprovalChoice.deny));
      expect(prompt.toolCallId, 'call_1');
      expect(
        prompt.deadline!.difference(engine.kernel.now),
        const Duration(minutes: 5),
      );
      expect(prompt.generation, 1);
      final snapshot = engine.sessions.snapshot(prompt.sessionId);
      expect(snapshot.prompts.single.id, prompt.id);

      final status = await engine.interactions.approve(
        prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
      expect(status, AnswerStatus.resolved);
      await engine.until(() => engine.count<TurnCompleted>() == 1);
      expect(tool.calls, hasLength(1));
      final settled = engine.events.whereType<PromptSettled>().single;
      expect(settled.by, PromptSettledBy.answer);
      expect(settled.choice, ApprovalChoice.once);
      expect(settled.answeredBy, Principal.owner.label);
    });

    test('answered twice keeps the first answer', () async {
      final tool = _contacts();
      final engine = _asking(tool);
      final prompt = await _open(engine);
      await engine.interactions.approve(
        prompt.id,
        ApprovalChoice.deny,
        by: Principal.owner,
      );
      expect(
        await engine.interactions.approve(
          prompt.id,
          ApprovalChoice.once,
          by: Principal.owner,
        ),
        AnswerStatus.alreadyResolved,
      );
      await engine.until(() => engine.count<TurnCompleted>() == 1);
      expect(tool.calls, isEmpty);
      expect(engine.count<PromptSettled>(), 1);
    });

    test(
      'that nobody gives is denied after the time in the settings',
      () async {
        final tool = _contacts();
        final engine = _asking(tool);
        engine.config.values['approvals.timeout'] = 0.02;
        final prompt = await _open(engine);
        await engine.until(() => engine.count<TurnCompleted>() == 1);
        expect(tool.calls, isEmpty);
        expect(
          engine.events.whereType<PromptSettled>().single.by,
          PromptSettledBy.timeout,
        );
        expect(
          await engine.interactions.approve(
            prompt.id,
            ApprovalChoice.once,
            by: Principal.owner,
          ),
          AnswerStatus.alreadyResolved,
        );
      },
    );

    test('that comes after the deadline does not count, although the timer '
        'slept with the phone', () async {
      final tool = _contacts();
      final engine = _asking(tool);
      final prompt = await _open(engine);
      engine.clock.advance(const Duration(minutes: 6));
      expect(
        await engine.interactions.approve(
          prompt.id,
          ApprovalChoice.once,
          by: Principal.owner,
        ),
        AnswerStatus.alreadyResolved,
      );
      await engine.until(() => engine.count<TurnCompleted>() == 1);
      expect(tool.calls, isEmpty);
    });

    test('is only for those who may approve', () async {
      final engine = _asking(_contacts());
      final prompt = await _open(engine);
      expect(_ana.canApprove, isFalse);
      await expectLater(
        engine.interactions.approve(prompt.id, ApprovalChoice.once, by: _ana),
        _refused(RefusalReason.permissionDenied),
      );
      expect(engine.interactions.open(), hasLength(1));
    });

    test('must be one of the offered choices, for a known prompt', () async {
      final engine = _asking(_contacts());
      final prompt = await _open(engine);
      await expectLater(
        engine.interactions.approve(
          prompt.id,
          ApprovalChoice.always,
          by: Principal.owner,
        ),
        _refused(RefusalReason.invalidParams),
      );
      await expectLater(
        engine.interactions.approve(
          'nope',
          ApprovalChoice.once,
          by: Principal.owner,
        ),
        _refused(RefusalReason.notFound),
      );
      await expectLater(
        engine.interactions.answer(prompt.id, const {}, by: Principal.owner),
        _refused(RefusalReason.invalidParams),
      );
    });

    test('is not waited for when nobody can give it', () async {
      final tool = _contacts();
      final engine = _asking(tool);
      final session = await engine.newSession(source: 'telegram');
      final end = await engine.ask(session.id, 'Contacts!', by: _group);
      expect(end.status, TurnStatus.complete);
      expect(tool.calls, isEmpty);
      expect(engine.count<PromptOpened>(), 0);
      expect(engine.lastMessages.last, contains('policy'));
    });

    test('for a request from a channel is notified even in the '
        'foreground', () async {
      final engine = _asking(_contacts());
      final session = await engine.newSession(source: 'telegram');
      final prompt = await _open(engine, by: _ana, session: session);
      final notice = engine.host.notifier.visible.values.single;
      expect(notice.kind, NoticeKind.approval);
      expect(notice.promptId, prompt.id);
      await engine.interactions.approve(
        prompt.id,
        ApprovalChoice.deny,
        by: Principal.owner,
      );
      expect(engine.host.notifier.visible, isEmpty);
    });

    test('is waited for when it cannot be notified', () async {
      final tool = _contacts();
      final engine = _asking(tool)
        ..host.notifier.error = const FormatException('No');
      final session = await engine.newSession(source: 'telegram');
      final prompt = await _open(engine, by: _ana, session: session);
      expect(tool.calls, isEmpty);
      engine.host.notifier.error = null;
      engine.host.update(isForeground: false);
      expect(engine.host.notifier.visible.values.single.promptId, prompt.id);
      await engine.interactions.approve(
        prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
      await engine.until(() => tool.calls.isNotEmpty);
      expect(engine.interactions.open(), isEmpty);
    });

    test('is notified when the user leaves the app', () async {
      final engine = _asking(_contacts());
      final prompt = await _open(engine);
      expect(engine.host.notifier.history, isEmpty);
      engine.host.update(isForeground: false);
      expect(engine.host.notifier.visible.values.single.promptId, prompt.id);
      engine.host.update(isForeground: false);
      expect(engine.host.notifier.history, hasLength(1));
    });
  });

  group('A question', () {
    const questions = [
      ClarifyQuestion(id: 'color', text: 'Which color?', choices: ['red']),
      ClarifyQuestion(id: 'size', text: 'Which size?'),
    ];

    late TestEngine engine;
    Map<String, String>? given;
    var isAnswered = false;
    var isTimeOver = false;

    setUp(() {
      given = null;
      isAnswered = false;
      engine = TestEngine(
        tools: [
          FakeTool(
            'clarify',
            toolset: 'planning',
            handler: (_, context) async {
              final reply = await engine.kernel.gate.askQuestions(
                context,
                questions,
              );
              given = reply?.answers;
              isTimeOver = reply?.isTimeOver ?? true;
              isAnswered = true;
              return ToolResult(text: '$given');
            },
          ),
        ],
        llm: FakeLlm(
          replies: [FakeLlm.callTool('clarify', {}), FakeLlm.say('Done.')],
        ),
      );
    });

    Future<ClarifyPrompt> open({Principal by = Principal.owner}) async {
      final session = await engine.newSession();
      await engine.submit(session.id, 'Paint it', by: by);
      await engine.until(() => engine.interactions.open().isNotEmpty);
      return engine.interactions.open().single as ClarifyPrompt;
    }

    test('gets its answers', () async {
      final prompt = await open();
      expect(prompt.questions, questions);
      await engine.interactions.answer(prompt.id, {
        'color': 'red',
      }, by: Principal.owner);
      await engine.until(() => isAnswered);
      expect(given, {'color': 'red'});
    });

    test('can be answered by the person who asked, not by others', () async {
      final prompt = await open(by: _ana);
      expect(
        engine.host.notifier.visible.values.single.kind,
        NoticeKind.question,
      );
      await expectLater(
        engine.interactions.answer(prompt.id, {'size': 'L'}, by: _group),
        _refused(RefusalReason.permissionDenied),
      );
      await expectLater(
        engine.interactions.answer(prompt.id, {'taste': 'L'}, by: _ana),
        _refused(RefusalReason.invalidParams),
      );
      await engine.interactions.answer(prompt.id, {'size': 'L'}, by: _ana);
      await engine.until(() => isAnswered);
      expect(given, {'size': 'L'});
    });

    test('without an answer returns nothing', () async {
      engine.config.values['approvals.timeout'] = 0.02;
      await open();
      await engine.until(() => isAnswered);
      expect(given, isNull);
    });

    test('keeps what was answered before the time was over', () async {
      engine.config.values['approvals.timeout'] = 0.05;
      final prompt = await open();
      final settled = engine.kernel.events.stream
          .where((event) => event is PromptSettled)
          .cast<PromptSettled>()
          .first;
      await engine.interactions.keepAnswers(prompt.id, {
        'color': 'red',
      }, by: Principal.owner);
      await engine.until(() => isAnswered);
      expect(given, {'color': 'red'});
      expect(isTimeOver, true);
      final end = await settled;
      expect(end.by, PromptSettledBy.timeout);
      expect(end.isPartlyAnswered, isTrue);
    });

    test('ends with the last answer, and takes a new one until then', () async {
      final prompt = await open(by: _ana);
      Future<AnswerStatus> keep(Map<String, String> answers, {Principal? by}) =>
          engine.interactions.keepAnswers(prompt.id, answers, by: by ?? _ana);
      await expectLater(
        keep({'color': 'blue'}, by: _group),
        _refused(RefusalReason.permissionDenied),
      );
      await keep({'color': 'red'});
      await keep({'color': 'green'});
      expect(engine.interactions.open(), hasLength(1));
      await keep({'size': ''});
      await engine.until(() => isAnswered);
      // The one that was skipped is not an answer.
      expect(given, {'color': 'green'});
      expect(isTimeOver, false);
      expect(await keep({'color': 'red'}), AnswerStatus.alreadyResolved);
    });

    test('has all of its time again after an answer, within limits', () async {
      final prompt = await open();
      final start = engine.clock.now();
      Future<AnswerStatus> isBusy() =>
          engine.interactions.keepAnswers(prompt.id, {}, by: Principal.owner);
      Duration end() =>
          engine.interactions.open().single.deadline!.difference(start);

      engine.clock.advance(const Duration(minutes: 4));
      await engine.interactions.keepAnswers(prompt.id, {
        'color': 'red',
      }, by: Principal.owner);
      expect(end(), const Duration(minutes: 9));
      expect(engine.interactions.open().single.origin, prompt.origin);
      for (var minute = 8; minute < 30; minute += 4) {
        engine.clock.advance(const Duration(minutes: 4));
        expect(await isBusy(), AnswerStatus.resolved);
      }
      expect(end(), const Duration(minutes: 30));
      // The phone slept, so no timer has noticed.
      engine.clock.advance(const Duration(minutes: 3));
      expect(
        await engine.interactions.answer(prompt.id, {
          'size': 'L',
        }, by: Principal.owner),
        AnswerStatus.alreadyResolved,
      );
      await engine.until(() => isAnswered);
      expect(given, {'color': 'red'});
      expect(isTimeOver, true);
    });

    test('starts its timer again after an answer', () {
      final timers = <Timer>[];
      return runZoned(
        () async {
          final prompt = await open();
          engine.clock.advance(const Duration(minutes: 3));
          await engine.interactions.keepAnswers(prompt.id, {
            'color': 'red',
          }, by: Principal.owner);
          expect(timers.map((timer) => timer.isActive), [false, true]);
          await engine.interactions.keepAnswers(prompt.id, {
            'size': 'L',
          }, by: Principal.owner);
          expect(timers.map((timer) => timer.isActive), [false, false]);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (_, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            if (duration == const Duration(minutes: 5)) timers.add(timer);
            return timer;
          },
        ),
      );
    });
  });

  test('two sessions can wait at the same time', () async {
    final tool = _contacts();
    final engine = TestEngine(
      tools: [tool],
      llm: FakeLlm(
        fallback: (request) => request.messages.length == 1
            ? FakeLlm.callTool('contacts', {})(request)
            : FakeLlm.say('Done.')(request),
      ),
    );
    final a = await engine.newSession();
    final b = await engine.newSession();
    await engine.submit(a.id, 'Go');
    await engine.submit(b.id, 'Go');
    await engine.until(() => engine.interactions.open().length == 2);
    final ofB = engine.interactions.open(sessionId: b.id).single;
    await engine.interactions.approve(
      ofB.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await engine.until(() => engine.count<TurnCompleted>() == 1);
    expect(engine.events.whereType<TurnCompleted>().single.sessionId, b.id);
    expect(engine.interactions.open().single.sessionId, a.id);
    expect(engine.sessions.active.single.id, a.id);
  });

  test(
    'a decision made without waiting is told apart from an answer',
    () async {
      final engine = TestEngine();
      final tool = _contacts();
      final decision = await engine.interactions.askApproval(
        ToolContext(
          agentId: 'default',
          sessionId: null,
          turnId: 't',
          callId: 'c',
          principal: Principal.system,
          workspace: '/',
          cancel: CancelToken()..cancel('over'),
        ),
        tool: tool.descriptor,
        action: tool.describe(const {}, const Phrases()),
        risk: ToolRisk.readPrivate,
        choices: const [],
      );
      expect(decision, isA<ApprovalDecision>());
      expect(decision.isAllowed, isFalse);
    },
  );
}
