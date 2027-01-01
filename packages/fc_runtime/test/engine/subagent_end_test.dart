import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

/// What the agent hears about a helper that did not simply do its work.
void main() {
  /// An agent that gives one task away, and a helper that answers with [child].
  TestEngine engineWith(
    ScriptedReply child, {
    int maxTurns = 30,
    String? home,
    bool hangsBelow = false,
  }) {
    late final TestEngine engine;
    return engine = TestEngine(
      home: home,
      tools: [
        FakeTool(
          'delegate_task',
          risk: ToolRisk.write,
          handler: (_, context) async {
            if (hangsBelow && context.principal.surface == Surface.subagent) {
              await context.cancel.whenCancelled;
            }
            final [helper] = await engine.kernel.subagents.spawn([
              SubagentTask(goal: 'Research hotels', maxTurns: maxTurns),
            ], context);
            return ToolResult(text: helper.id);
          },
        ),
        FakeTool('read'),
      ],
      llm: FakeLlm(
        fallback: (request) =>
            request.system.context.contains('You are a subagent')
            ? child(request)
            : request.messages.length == 1
            ? FakeLlm.callTool('delegate_task', {})(request)
            : FakeLlm.say('ok')(request),
      ),
    );
  }

  Future<String> report(TestEngine engine) async {
    await engine.until(() => engine.count<TurnCompleted>() == 3);
    return engine.lastMessages.last;
  }

  test('one that the user stopped is not started again', () async {
    final engine = engineWith(FakeLlm.hang());
    final chat = await engine.newSession();
    await engine.ask(chat.id, 'Find hotels');
    SubagentHandle helper() => engine.subagents.of(chat.id).single;
    await engine.until(() => helper().status == 'running');
    await engine.prompts.interrupt(helper().sessionId);
    expect(
      await report(engine),
      allOf(contains('Status: interrupted'), contains('The user stopped it.')),
    );
    expect(
      engine.subagents.endingOf(helper().id),
      'It was stopped before it was done.',
    );
  });

  test('one that was stopped before it began is the same', () async {
    final engine = engineWith(FakeLlm.hang());
    // There is room for two.
    for (var busy = 1; busy <= 2; busy++) {
      final other = await engine.newSession();
      await engine.ask(other.id, 'Find hotels');
      await engine.until(
        () => engine.subagents.of(other.id).single.status == 'running',
      );
    }
    final chat = await engine.newSession();
    await engine.ask(chat.id, 'Find hotels');
    final helper = engine.subagents.of(chat.id).single;
    expect(helper.status, 'queued');
    final [waiting] = engine.kernel.store.admissions.open(helper.sessionId);
    await engine.prompts.cancel(waiting.id);
    await engine.until(
      () => engine.lastMessages.last.contains('The user stopped it.'),
    );
  });

  test('a failure has its reason, in our words', () async {
    for (final (failure, reason) in [
      (LlmFailure.modelNotFound, 'This model cannot be used.'),
      (LlmFailure.billing, 'There is no credit left'),
      (LlmFailure.unknown, 'Something went wrong.'),
    ]) {
      final engine = engineWith(FakeLlm.fail(failure));
      final chat = await engine.newSession();
      await engine.ask(chat.id, 'Find hotels');
      final said = await report(engine);
      expect(said, allOf(contains('Status: failed'), contains(reason)));
      expect(said, isNot(contains('Details')));
      expect(
        said.contains('another model'),
        failure != LlmFailure.unknown,
        reason: failure.name,
      );
      expect(
        engine.subagents.endingOf(engine.subagents.of(chat.id).single.id),
        contains(reason),
      );
    }
  });

  test(
    'one that was cut off with the app was not stopped by the user',
    () async {
      final home = newHome();
      final first = engineWith(
        FakeLlm.callTool('delegate_task', {}),
        home: home,
        hangsBelow: true,
      );
      final chat = await first.newSession();
      await first.ask(chat.id, 'Find hotels');
      await first.until(() => first.toolBox.tools.first.calls.length == 2);
      final second = engineWith(
        FakeLlm.say('Ten hotels.'),
        home: crashImage(home, 'image'),
      );
      await second.until(() => second.llm.requests.isNotEmpty);
      final said = second.lastMessages.last;
      expect(said, contains('The app was closed'));
      expect(said, isNot(contains('The user stopped it')));
    },
  );

  test('one without steps left says so', () async {
    final engine = engineWith(
      (request) => request.messages.length < 4
          ? FakeLlm.callTool('read', {})(request)
          : FakeLlm.say('I looked at two of ten hotels.')(request),
      maxTurns: 2,
    );
    final chat = await engine.newSession();
    await engine.ask(chat.id, 'Find hotels');
    expect(
      await report(engine),
      allOf(contains('used up its steps'), contains('two of ten')),
    );
  });

  test('one that did its work has nothing to explain', () async {
    final engine = engineWith(FakeLlm.say('Ten hotels.'));
    final chat = await engine.newSession();
    await engine.ask(chat.id, 'Find hotels');
    final said = await report(engine);
    expect(said, isNot(contains('The user stopped it')));
    expect(said, isNot(contains('steps')));
    expect(
      engine.subagents.endingOf(engine.subagents.of(chat.id).single.id),
      isNull,
    );
  });
}
