import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);

/// Hands its goals to subagents.
FakeTool _delegate(TestEngine Function() engine, {int maxTurns = 30}) =>
    FakeTool(
      'delegate_task',
      toolset: 'planning',
      risk: ToolRisk.write,
      handler: (arguments, context) async {
        final handles = await engine().kernel.subagents.spawn([
          for (final goal in arguments.strings('goals'))
            SubagentTask(goal: goal, maxTurns: maxTurns),
        ], context);
        return ToolResult(text: [for (final h in handles) h.id].join(','));
      },
    );

bool _isChild(LlmRequest request) =>
    request.system.context.contains('You are a subagent');

void main() {
  test('works in a session of its own and reports back once', () async {
    late final TestEngine engine;
    var parentCalls = 0;
    final read = FakeTool('read');
    engine = TestEngine(
      tools: [_delegate(() => engine), read],
      llm: FakeLlm(
        fallback: (request) {
          if (_isChild(request)) {
            return request.messages.length == 1
                ? FakeLlm.callTool('read', {})(request)
                : FakeLlm.say('It is 21 degrees.')(request);
          }
          return switch (++parentCalls) {
            1 => FakeLlm.callTool('delegate_task', {
              'goals': ['Find the weather'],
            })(request),
            2 => FakeLlm.say('I asked somebody.')(request),
            _ => FakeLlm.say('21 degrees, by the way.')(request),
          };
        },
      ),
    );
    final session = await engine.newSession(source: 'telegram');
    const target = DeliveryTarget(channel: 'telegram', chatId: '7');
    final end = await engine.ask(
      session.id,
      'What is the weather?',
      by: _ana,
      deliver: target,
    );
    expect(end.text, 'I asked somebody.');
    await engine.until(() => engine.count<TurnCompleted>() == 3);
    await engine.settled();

    final [handle] = engine.subagents.of(session.id);
    expect(handle.status, 'completed');
    expect(handle.text, 'It is 21 degrees.');
    final child = engine.sessions.find(handle.sessionId)!;
    expect(child.parentId, session.id);
    expect(child.source, SessionSource.subagent);
    expect(
      [for (final e in engine.events.whereType<SubagentChanged>()) e.status],
      ['queued', 'running', 'completed'],
    );
    expect(
      {for (final e in engine.events.whereType<SubagentChanged>()) e.sessionId},
      {session.id},
    );

    // The report is for the agent, and its answer goes where the user is.
    expect(
      engine.transcript(session.id).last,
      'assistant: 21 degrees, by the '
      'way.',
    );
    expect(engine.lastMessages.last, contains('It is 21 degrees.'));
    final texts = [
      for (final delivery in engine.store.deliveries.due(engine.kernel.now))
        delivery.message.text,
    ];
    expect(texts, ['I asked somebody.', '21 degrees, by the way.']);
    // Its tools worked for the same person.
    final context = engine.toolBox.contexts.last;
    expect(context.principal.surface, Surface.subagent);
    expect(engine.host.leases.held, isEmpty);
  });

  test('may be asked for approval as far as its parent may', () async {
    late final TestEngine engine;
    final contacts = FakeTool('contacts', risk: ToolRisk.readPrivate);
    engine = TestEngine(
      tools: [_delegate(() => engine), contacts],
      llm: FakeLlm(
        fallback: (request) {
          final isFirst = request.messages.length == 1;
          if (_isChild(request)) {
            return isFirst
                ? FakeLlm.callTool('contacts', {})(request)
                : FakeLlm.say('Found.')(request);
          }
          return isFirst
              ? FakeLlm.callTool('delegate_task', {
                  'goals': ['Find Ben'],
                })(request)
              : FakeLlm.say('ok')(request);
        },
      ),
    );
    final session = await engine.newSession();
    await engine.submit(session.id, 'Call Ben');
    await engine.until(() => engine.interactions.open().isNotEmpty);
    final prompt = engine.interactions.open().single;
    // The user looks at the conversation they started, not at the child.
    expect(prompt.sessionId, session.id);
    await engine.interactions.approve(
      prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await engine.until(() => contacts.calls.isNotEmpty);
  });

  test('cannot start subagents, nor touch those of others', () async {
    final engine = TestEngine();
    final session = await engine.newSession();
    ToolContext context(Principal by, String? sessionId) => ToolContext(
      agentId: 'default',
      sessionId: sessionId,
      turnId: 't',
      callId: 'c',
      principal: by,
      workspace: '/',
      cancel: CancelToken(),
    );
    await expectLater(
      engine.subagents.spawn(
        const [SubagentTask(goal: 'x')],
        context(
          const Principal(
            id: 'subagent:1',
            surface: Surface.subagent,
            label: 'Subagent',
          ),
          session.id,
        ),
      ),
      throwsA(isA<RuntimeRefusal>()),
    );
    await expectLater(
      engine.subagents.spawn(
        List.filled(9, const SubagentTask(goal: 'x')),
        context(Principal.owner, session.id),
      ),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => refusal.detail,
          'detail',
          'Give between 1 and 8 tasks.',
        ),
      ),
    );
    engine.llm.fallback = FakeLlm.hang();
    final [handle] = await engine.subagents.spawn(const [
      SubagentTask(goal: 'x'),
    ], context(Principal.owner, session.id));
    final other = await engine.newSession();
    final stranger = context(Principal.owner, other.id);
    expect(await engine.subagents.stop(handle.id, stranger), isFalse);
    expect(await engine.subagents.steer(handle.id, 'x', stranger), isFalse);
    await engine.until(() => engine.count<TurnStarted>() == 1);
    final owner = context(Principal.owner, session.id);
    expect(await engine.subagents.steer(handle.id, 'faster', owner), isTrue);
    expect(await engine.subagents.stop(handle.id, owner), isTrue);
    await engine.settled();
    expect(engine.subagents.of(session.id).single.status, 'interrupted');
    // Whoever stopped it needs no report.
    expect(engine.transcript(session.id), isEmpty);
    expect(engine.count<TurnStarted>(), 1);
  });

  test('at most two work at once, and the user is not kept waiting', () async {
    late final TestEngine engine;
    engine = TestEngine(
      tools: [_delegate(() => engine)],
      llm: FakeLlm(
        fallback: (request) => _isChild(request)
            ? FakeLlm.hang()(request)
            : request.messages.length == 1
            ? FakeLlm.callTool('delegate_task', {
                'goals': ['1', '2', '3', '4'],
              })(request)
            : FakeLlm.say('ok')(request),
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    await engine.settled();
    expect(
      engine.subagents.of(session.id).map((h) => h.status).toList()..sort(),
      ['queued', 'queued', 'running', 'running'],
    );
    final end = await engine.ask(session.id, 'Still there?');
    expect(end.text, 'ok');
  });

  test('is stopped with the turn that started it', () async {
    late final TestEngine engine;
    engine = TestEngine(
      tools: [_delegate(() => engine)],
      llm: FakeLlm(
        fallback: (request) => _isChild(request)
            ? FakeLlm.hang()(request)
            : request.messages.length == 1
            ? FakeLlm.callTool('delegate_task', {
                'goals': ['1'],
              })(request)
            : FakeLlm.hang()(request),
      ),
    );
    final session = await engine.newSession();
    await engine.submit(session.id, 'Go');
    await engine.until(() => engine.count<TurnStarted>() == 2);
    await engine.prompts.interrupt(session.id);
    await engine.settled();
    expect(engine.subagents.of(session.id).single.status, 'interrupted');
    expect(engine.count<TurnStarted>(), 2);
    expect(engine.host.leases.held, isEmpty);
  });

  test('that fails is reported, too', () async {
    late final TestEngine engine;
    engine = TestEngine(
      tools: [_delegate(() => engine)],
      llm: FakeLlm(
        fallback: (request) => _isChild(request)
            ? FakeLlm.fail(LlmFailure.billing)(request)
            : request.messages.length == 1
            ? FakeLlm.callTool('delegate_task', {
                'goals': ['1'],
              })(request)
            : FakeLlm.say('ok')(request),
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    await engine.until(() => engine.count<TurnCompleted>() == 3);
    expect(engine.lastMessages.last, contains('Status: failed'));
  });

  test('that fails hands over what it had found, not the error', () async {
    final engine = TestEngine(
      llm: FakeLlm(
        fallback: FakeLlm.fail(LlmFailure.auth, partial: 'It is in Lisbon.'),
      ),
    );
    final session = await engine.newSession();
    await engine.subagents.spawn(
      const [SubagentTask(goal: 'Find it')],
      ToolContext(
        agentId: 'default',
        sessionId: session.id,
        principal: Principal.owner,
        workspace: '/data/agents/default/workspace',
        cancel: CancelToken(),
      ),
    );
    await engine.until(
      () => engine.subagents.of(session.id).single.status == 'failed',
    );
    expect(engine.subagents.of(session.id).single.text, 'It is in Lisbon.');
  });

  test('goes on after a crash, and its report comes once', () async {
    final home = newHome();
    ScriptedReply model({required bool isStuck}) => (request) {
      if (_isChild(request)) {
        return isStuck
            ? FakeLlm.hang()(request)
            : FakeLlm.say('Result.')(request);
      }
      return request.messages.length == 1
          ? FakeLlm.callTool('delegate_task', {
              'goals': ['1'],
            })(request)
          : FakeLlm.say('ok')(request);
    };
    late final TestEngine first;
    first = TestEngine(
      home: home,
      tools: [_delegate(() => first)],
      llm: FakeLlm(fallback: model(isStuck: true)),
    );
    final session = await first.newSession();
    await first.ask(session.id, 'Go');
    await first.until(() => first.count<TurnStarted>() == 2);
    final image = crashImage(home, 'image');

    late final TestEngine second;
    second = TestEngine(
      home: image,
      tools: [_delegate(() => second)],
      llm: FakeLlm(fallback: model(isStuck: false)),
      seed: 2,
    );
    await second.until(() => second.count<TurnCompleted>() == 2);
    await second.settled();
    expect(second.subagents.of(session.id).single.status, 'completed');
    expect(second.lastMessages.last, contains('Result.'));

    // Another start finds nothing left to do.
    final third = TestEngine(home: crashImage(image, 'image2'), seed: 3);
    await third.settled();
    expect(third.count<TurnStarted>(), 0);
  });

  test('is deleted with its parent, even while it works', () async {
    late final TestEngine engine;
    engine = TestEngine(
      tools: [_delegate(() => engine)],
      llm: FakeLlm(
        fallback: (request) => _isChild(request)
            ? FakeLlm.hang(partial: 'Work')(request)
            : request.messages.length == 1
            ? FakeLlm.callTool('delegate_task', {
                'goals': ['1'],
              })(request)
            : FakeLlm.say('ok')(request),
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    await engine.until(() => engine.count<TurnStarted>() == 2);
    final child = engine.subagents.of(session.id).single.sessionId;
    final receipt = await engine.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'd',
        change: const DeleteSession(),
      ),
      by: Principal.owner,
    );
    expect(receipt.deletedIds, unorderedEquals([session.id, child]));
    await engine.settled();
    expect(engine.sessions.find(child), isNull);
    expect(engine.host.leases.held, isEmpty);
  });
}
