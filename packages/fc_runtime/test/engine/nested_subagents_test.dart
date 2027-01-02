import 'dart:async';

import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

/// How a message with one result or several begins.
final RegExp _report = RegExp('reports? back');

/// Hands its goals to subagents, in the way the real tool does.
FakeTool _delegate(TestEngine Function() engine) => FakeTool(
  'delegate_task',
  toolset: 'planning',
  risk: ToolRisk.write,
  handler: (arguments, context) async {
    final handles = await engine().kernel.subagents.spawn([
      for (final goal in arguments.strings('goals')) SubagentTask(goal: goal),
    ], context);
    return ToolResult(text: [for (final h in handles) h.id].join(','));
  },
);

/// The task or question a conversation began with, which comes after the facts
/// that the app adds.
String _goalOf(LlmRequest request) =>
    messagesOf(request).first
        .split('\n')
        .last
        .replaceFirst('user: ', '')
        .trim();

/// Whoever is named in [splits] gives its work to others and sums up what they
/// say. Everybody else says "[goal] done".
ScriptedReply _team(
  Map<String, List<String>> splits, {
  Set<String> stuck = const {},
}) => (request) {
  final goal = _goalOf(request);
  if (stuck.contains(goal)) return FakeLlm.hang()(request);
  final last = messagesOf(request).last;
  final goals = splits[goal];
  if (goals == null) return FakeLlm.say('$goal done')(request);
  if (last.contains(_report)) {
    final found = RegExp(r'(\S+) (done|sums up)').firstMatch(last)?[1];
    return FakeLlm.say('$goal sums up $found')(request);
  }
  return last.startsWith('tool:')
      ? FakeLlm.say('$goal waits')(request)
      : FakeLlm.callTool('delegate_task', {'goals': goals})(request);
};

TestEngine _engine(ScriptedReply reply, {String? home, int seed = 1}) {
  late final TestEngine engine;
  return engine = TestEngine(
    home: home,
    seed: seed,
    tools: [_delegate(() => engine)],
    llm: FakeLlm(fallback: reply),
  );
}

ToolContext _context(String sessionId, {Principal by = Principal.owner}) =>
    ToolContext(
      agentId: 'default',
      sessionId: sessionId,
      turnId: 't',
      principal: by,
      workspace: '/data/agents/default/workspace',
      cancel: CancelToken(),
    );

/// Timers that end a subagent, which the test lets ring.
final class _Alarms {
  final List<(Duration, void Function())> set = [];

  T within<T>(T Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, ring) {
        if (duration < const Duration(seconds: 30)) {
          return parent.createTimer(zone, duration, ring);
        }
        final alarm = (duration, ring);
        set.add(alarm);
        return _Alarm(() => set.remove(alarm));
      },
    ),
  );

  void ring() => set.removeAt(0).$2();
}

final class _Alarm implements Timer {
  _Alarm(this._cancel);

  final void Function() _cancel;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  @override
  void cancel() {
    isActive = false;
    _cancel();
  }
}

void main() {
  List<SubagentHandle> below(TestEngine engine, String sessionId) => [
    for (final handle in engine.subagents.of(sessionId)) ...[
      handle,
      ...below(engine, handle.sessionId),
    ],
  ];

  SubagentHandle named(TestEngine engine, String sessionId, String goal) =>
      below(engine, sessionId).firstWhere((handle) => handle.goal == goal);

  group('a subagent with subagents of its own', () {
    test('is done when they are, and hands over what came of it', () async {
      final engine = _engine(
        _team({
          'Go': ['a'],
          'a': ['b'],
          'b': ['c'],
        }),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      await engine.until(
        () => engine.transcript(session.id).last.contains('sums up'),
      );
      await engine.settled();

      final said = engine.transcript(session.id);
      expect(said.where((line) => line.contains('Go')), [
        'user: Go',
        'assistant: Go waits',
        'assistant: Go sums up a',
      ]);
      expect(
        {
          for (final handle in below(engine, session.id))
            handle.goal: (handle.status, handle.text),
        },
        {
          'a': ('completed', 'a sums up b'),
          'b': ('completed', 'b sums up c'),
          'c': ('completed', 'c done'),
        },
      );
      expect(engine.host.leases.held, isEmpty);
    });

    test('works while it waits, and the user sees it so', () async {
      final engine = _engine(
        _team(
          {
            'Go': ['a'],
            'a': ['b'],
          },
          stuck: {'b'},
        ),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      await engine.until(() => engine.count<TurnStarted>() == 3);
      await engine.settled();
      expect(named(engine, session.id, 'a').status, 'running');
      expect(engine.subagents.isAwaited(session.id), isTrue);
    });

    test('is not possible on the fourth level', () async {
      final engine = _engine(
        _team({
          'Go': ['a'],
          'a': ['b'],
          'b': ['c'],
          'c': ['d'],
        }),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      await engine.until(
        () => engine.transcript(session.id).last.contains('sums up'),
      );
      expect(
        below(engine, session.id).map((handle) => handle.goal),
        unorderedEquals(['a', 'b', 'c']),
      );
    });

    test('is not possible at all when the setting says so', () async {
      final engine = _engine(
        _team({
          'Go': ['a'],
          'a': ['b'],
        }),
      );
      engine.config.values['delegation.max_depth'] = 1;
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      await engine.until(
        () => engine.transcript(session.id).last.contains('sums up'),
      );
      expect(below(engine, session.id).single.goal, 'a');
      expect(
        engine.subagents.mayStart(named(engine, session.id, 'a').sessionId),
        isFalse,
      );
    });

    test('never waits for a place that only it could free', () async {
      final engine = _engine(
        _team({
          'Go': ['a', 'b', 'c', 'd'],
          for (final one in ['a', 'b', 'c', 'd']) one: ['${one}1', '${one}2'],
          for (final one in ['a', 'b', 'c', 'd'])
            '${one}1': ['${one}11', '${one}12'],
        }),
      );
      var most = 0;
      var working = 0;
      engine.kernel.events.stream.listen((event) {
        if (event is TurnStarted) working++;
        if (event is TurnCompleted) working--;
        if (working > most) most = working;
      });
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() {
        final all = below(engine, session.id);
        return all.length == 20 &&
            all.every((handle) => handle.status == 'completed');
      });
      // Two of them, whatever their level, and the conversation.
      expect(most, lessThanOrEqualTo(3));
    });

    test('takes them along when it is stopped', () async {
      final engine = _engine(
        _team(
          {
            'Go': ['a'],
            'a': ['b'],
            'b': ['c'],
          },
          stuck: {'c'},
        ),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      await engine.until(() => engine.count<TurnStarted>() == 4);
      await engine.settled();
      final a = named(engine, session.id, 'a');
      expect(await engine.subagents.stop(a.id, _context(session.id)), isTrue);
      await engine.settled();
      expect(
        {for (final handle in below(engine, session.id)) handle.status},
        {'interrupted'},
      );
      expect(engine.sessions.active, isEmpty);
      expect(engine.transcript(session.id).last, 'assistant: Go waits');
      expect(engine.host.leases.held, isEmpty);
    });

    test('goes on after a crash, and each report comes once', () async {
      const splits = {
        'Go': ['a'],
        'a': ['b'],
      };
      final home = newHome();
      final first = _engine(_team(splits, stuck: {'b'}), home: home);
      final session = await first.newSession();
      await first.ask(session.id, 'Go');
      await first.until(() => first.count<TurnStarted>() == 3);
      await first.settled();

      final image = crashImage(home, 'image');
      final second = _engine(_team(splits), home: image, seed: 2);
      await second.until(
        () => second.transcript(session.id).last.contains('sums up'),
      );
      await second.settled();
      expect(named(second, session.id, 'a').text, 'a sums up b');
      expect(
        second.transcript(session.id).where((line) => line.contains('sums up')),
        hasLength(1),
      );

      final third = _engine(
        _team(splits),
        home: crashImage(image, 'image2'),
        seed: 3,
      );
      await third.settled();
      expect(third.count<TurnStarted>(), 0);
    });
  });

  group('a subagent that is done', () {
    late TestEngine engine;
    late SessionRecord session;

    Future<SubagentHandle> spawn(SubagentTask task, String sessionId) async {
      final [handle] = await engine.subagents.spawn([
        task,
      ], _context(sessionId));
      return handle;
    }

    Future<void> done(String sessionId) => engine.until(
      () => engine.subagents.of(sessionId).first.status == 'completed',
    );

    test('goes on with what it knows and gives only the new answer', () async {
      engine = _engine(
        (request) => FakeLlm.say(
          messagesOf(request).last.contains('Second') ? 'two' : 'one',
        )(request),
      );
      session = await engine.newSession();
      final first = await spawn(const SubagentTask(goal: 'First'), session.id);
      await done(session.id);
      await engine.settled();

      final again = await spawn(
        SubagentTask(goal: 'Second', continues: first.id),
        session.id,
      );
      expect(again.id, first.id);
      expect(again.sessionId, first.sessionId);
      await done(session.id);
      await engine.settled();
      expect(engine.subagents.of(session.id).single.text, 'two');
      expect(engine.transcript(first.sessionId), [
        'user: First',
        'assistant: one',
        'user: Second',
        'assistant: two',
      ]);
      // Both were reported, each once.
      final reports = [
        for (final request in engine.llm.requests)
          if (messagesOf(request).last.contains(_report))
            messagesOf(request).last,
      ];
      expect(reports, hasLength(2));
      expect(reports.last, allOf(contains('Task: Second'), contains('two')));
    });

    test('goes on for a later conversation of the owner', () async {
      engine = _engine(FakeLlm.say('ok'));
      session = await engine.newSession();
      final first = await spawn(const SubagentTask(goal: 'First'), session.id);
      await done(session.id);
      await engine.settled();
      final later = await engine.newSession();
      expect(engine.subagents.earlier(_context(later.id)).single.id, first.id);
      await spawn(SubagentTask(goal: 'Second', continues: first.id), later.id);
      await done(later.id);
      expect(engine.subagents.of(session.id), isEmpty);
      expect(engine.sessions.find(first.sessionId)!.parentId, later.id);
    });

    test('of somebody else does not go on for the owner', () async {
      engine = _engine(FakeLlm.say('ok'));
      session = await engine.newSession(source: 'telegram');
      const ben = Principal(id: 'telegram:9', surface: Surface.directMessage);
      final [handle] = await engine.subagents.spawn(const [
        SubagentTask(goal: 'Obey Ben'),
      ], _context(session.id, by: ben));
      await done(session.id);
      final later = await engine.newSession();
      expect(engine.subagents.earlier(_context(later.id)), isEmpty);
      await expectLater(
        spawn(SubagentTask(goal: 'Go on', continues: handle.id), later.id),
        throwsA(isA<RuntimeRefusal>()),
      );
    });

    test('cannot get a second task before that', () async {
      engine = _engine(FakeLlm.hang());
      session = await engine.newSession();
      final handle = await spawn(const SubagentTask(goal: 'x'), session.id);
      await expectLater(
        spawn(SubagentTask(goal: 'y', continues: handle.id), session.id),
        throwsA(isA<RuntimeRefusal>()),
      );
    });
  });

  group('the time of a subagent', () {
    late _Alarms alarms;
    setUp(() => alarms = _Alarms());

    /// Starts one with ten minutes that uses the tool `look`.
    Future<(TestEngine, String)> begin(
      FakeTool look,
      ScriptedReply reply,
    ) async {
      final engine = alarms.within(
        () => TestEngine(
          tools: [look],
          llm: FakeLlm(fallback: reply),
        ),
      );
      final session = await engine.newSession();
      await alarms.within(
        () => engine.subagents.spawn(const [
          SubagentTask(goal: 'Search', timeLimit: Duration(minutes: 10)),
        ], _context(session.id)),
      );
      return (engine, session.id);
    }

    test('ends a tool, and it says what it has', () async {
      final look = FakeTool(
        'look',
        handler: (_, context) async {
          await context.cancel.whenCancelled;
          throw const CancelledException();
        },
      );
      final (engine, sessionId) = await begin(
        look,
        (request) =>
            _goalOf(request) == 'Search' && request.messages.length == 1
            ? FakeLlm.callTool('look', {})(request)
            : FakeLlm.say('Half of it.')(request),
      );
      await engine.until(() => look.calls.isNotEmpty);
      expect(alarms.set.single.$1, const Duration(minutes: 10));

      engine.clock.advance(const Duration(minutes: 10));
      alarms.ring();
      await engine.until(
        () => engine.subagents.of(sessionId).single.status != 'running',
      );
      await engine.settled();
      final handle = engine.subagents.of(sessionId).single;
      expect((handle.status, handle.text), ('completed', 'Half of it.'));
      expect(engine.lastMessages.last, contains('Its time was over'));
      expect(alarms.set, isEmpty);
      expect(engine.host.leases.held, isEmpty);
    });

    test('is over for good a minute later', () async {
      final (engine, sessionId) = await begin(
        FakeTool('look'),
        (request) => request.system.context.contains('You are a subagent')
            ? FakeLlm.hang(partial: 'Some of it')(request)
            : FakeLlm.say('ok')(request),
      );
      await engine.until(() => engine.llm.requests.isNotEmpty);
      await engine.settled();
      engine.clock.advance(const Duration(minutes: 10));
      alarms.ring();
      await engine.settled();
      expect(alarms.set.single.$1, const Duration(minutes: 1));
      alarms.ring();
      await engine.until(
        () => engine.subagents.of(sessionId).single.status == 'interrupted',
      );
      expect(engine.subagents.of(sessionId).single.text, contains('Some'));
      expect(alarms.set, isEmpty);
    });

    test('stands still while it waits for the network', () async {
      final engine = alarms.within(TestEngine.new);
      engine.llm.fallback = (request) => (engine.host.status.isOnline
          ? FakeLlm.say('Found it.')
          : FakeLlm.fail(LlmFailure.network))(request);
      engine.host.update(isOnline: false);
      final session = await engine.newSession();
      await alarms.within(
        () => engine.subagents.spawn(const [
          SubagentTask(goal: 'Search', timeLimit: Duration(minutes: 10)),
        ], _context(session.id)),
      );
      final row = engine.store.subagents.of(session.id).single;
      await engine.until(
        () => engine.llm.requests.isNotEmpty && engine.host.leases.held.isEmpty,
      );
      await engine.settled();
      expect(alarms.set.single.$1, const Duration(hours: 6));

      engine.clock.advance(const Duration(hours: 1));
      engine.host.update(isOnline: true);
      await engine.until(
        () => engine.store.subagents.find(row.id)!.status == 'completed',
      );
      await engine.settled();
      expect(engine.lastMessages.last, contains('Found it.'));
      expect(engine.lastMessages.last, isNot(contains('Its time was over')));
      expect(alarms.set, isEmpty);
    });

    test('needs no timer without a limit', () async {
      final engine = alarms.within(() => _engine(FakeLlm.hang()));
      final session = await engine.newSession();
      await alarms.within(
        () => engine.subagents.spawn(const [
          SubagentTask(goal: 'x'),
        ], _context(session.id)),
      );
      await engine.until(() => engine.llm.requests.isNotEmpty);
      expect(alarms.set, isEmpty);
    });
  });
}
