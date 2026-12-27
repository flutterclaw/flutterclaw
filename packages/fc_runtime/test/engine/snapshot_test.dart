import 'dart:async';
import 'dart:math';

import 'support/client_view.dart';
import 'support/engine.dart';

/// A model that does something different in every call, in small steps.
ScriptedReply _moody(Random random) => (request) {
  final id = '${random.nextInt(1 << 30)}';
  ToolCallPart call(int n, String name) =>
      ToolCallPart(id: '$id-$n', name: name, argumentsJson: '{"n":"$id-$n"}');
  final text = List.filled(random.nextInt(6), 'word ').join();
  return switch (random.nextInt(10)) {
    0 || 1 => FakeLlm.callTools([call(0, 'read'), call(1, 'read')], text: text),
    2 => FakeLlm.callTools([call(0, 'send')], text: text),
    3 => FakeLlm.callTools([call(0, 'contacts')], text: text),
    4 => FakeLlm.fail(LlmFailure.network, partial: text),
    5 => FakeLlm.say(''),
    6 => FakeLlm.fail(LlmFailure.billing, partial: text),
    _ => FakeLlm.say(
      '${text}end',
      chunk: 3,
      reasoning: random.nextBool() ? 'hm' : '',
    ),
  }(request);
};

void main() {
  test('a client that joins at any time sees what the others see', () async {
    for (var seed = 0; seed < 60; seed++) {
      await _run(Random(seed), seed);
    }
  });
}

Future<void> _run(Random random, int seed) async {
  late final TestEngine engine;
  FakeTool tool(String name, ToolRisk risk) => FakeTool(
    name,
    risk: risk,
    isParallelSafe: name == 'read',
    handler: (arguments, context) async {
      for (var i = random.nextInt(4); i > 0; i--) {
        await context.cancel.delay(Duration.zero);
      }
      return ToolResult(text: 'result ${arguments['n']}');
    },
  );
  engine = TestEngine(
    seed: seed,
    tools: [
      tool('read', ToolRisk.read),
      tool('send', ToolRisk.outbound),
      tool('contacts', ToolRisk.readPrivate),
    ],
    llm: FakeLlm(fallback: _moody(random)),
  );
  final session = await engine.newSession(title: null);
  final views = [ClientView(engine.sessions.snapshot(session.id))];
  void join() => views.add(ClientView(engine.sessions.snapshot(session.id)));

  engine.kernel.events.stream
      .where((event) => event.sessionId == session.id)
      .listen((event) {
        // First what the event did, then some newcomers.
        for (final view in views) {
          view.apply(event);
        }
        if (random.nextInt(6) == 0) join();
        if (event case PromptOpened(:final prompt)) {
          Timer.run(
            () => engine.interactions
                .approve(
                  prompt.id,
                  random.nextBool() ? ApprovalChoice.once : ApprovalChoice.deny,
                  by: Principal.owner,
                )
                // It may be stopped by then.
                .ignore(),
          );
        }
        // Somebody presses buttons from inside a listener now and then.
        switch (random.nextInt(60)) {
          case 0:
            engine.prompts.interrupt(session.id).ignore();
          case 1:
            engine.prompts
                .redirect(session.id, 'other way', by: Principal.owner)
                .ignore();
          case 2:
            engine.prompts
                .steer(session.id, 'a note', by: Principal.owner)
                .ignore();
          case 3:
            engine.prompts.resumeQueue(session.id).ignore();
        }
      });

  void check() {
    for (final view in views.skip(1)) {
      expect('$view', '${views.first}', reason: 'seed $seed');
    }
    expect(
      '${ClientView(engine.sessions.snapshot(session.id))}',
      '${views.first}',
      reason: 'seed $seed, a newcomer',
    );
  }

  for (var i = 0; i < 4; i++) {
    await engine.submit(session.id, 'prompt $i');
    for (var step = random.nextInt(30); step > 0; step--) {
      await Future<void>.delayed(Duration.zero);
      if (random.nextInt(4) == 0) {
        join();
        check();
      }
    }
  }
  await engine.prompts.resumeQueue(session.id);
  await engine.until(() {
    if (engine.store.admissions.open(session.id).isEmpty) return true;
    unawaited(engine.prompts.resumeQueue(session.id));
    return false;
  });
  await engine.settled();
  check();
  await engine.close();
}
