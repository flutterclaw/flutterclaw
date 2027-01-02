import 'dart:async';

import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

/// What becomes of helpers when the user takes back what they were started for,
/// or stops them.
void main() {
  late TestEngine engine;

  /// Goals of the helpers that were asked, and what ends them.
  late Map<String, Completer<void>> helpers;

  TestEngine open({String? home, int seed = 1}) {
    late final TestEngine opened;
    return opened = TestEngine(
      home: home,
      seed: seed,
      tools: [
        FakeTool(
          'delegate_task',
          toolset: 'planning',
          risk: ToolRisk.write,
          handler: (arguments, context) async {
            await opened.kernel.subagents.spawn([
              for (final goal in arguments.strings('goals'))
                SubagentTask(goal: goal),
            ], context);
            return const ToolResult(text: 'They work in the background.');
          },
        ),
      ],
      llm: FakeLlm(
        fallback: (request) async* {
          final last = request.messages.last.text;
          if (request.system.context.contains('You are a subagent')) {
            final goal = RegExp(r'Find \w+').firstMatch(last)![0]!;
            final gate = helpers.putIfAbsent(goal, Completer<void>.new);
            await request.cancel.race(gate.future);
            yield* FakeLlm.say('Here is: $goal')(request);
            return;
          }
          final asked = RegExp(r'Find \w+').firstMatch(last)?[0];
          if (request.messages.last.role == LlmRole.tool &&
              request.messages.any(
                (message) => message.text.contains('Wait'),
              )) {
            yield* FakeLlm.hang()(request);
            return;
          }
          yield* request.messages.last.role == LlmRole.user &&
                  asked != null &&
                  !last.contains('[System note')
              ? FakeLlm.callTool('delegate_task', {
                  'goals': [asked],
                })(request)
              : FakeLlm.say('ok')(request);
        },
      ),
    );
  }

  setUp(() {
    helpers = {};
    engine = open();
  });

  Future<void> rewind(String sessionId, String text) async {
    final message = engine.sessions
        .messages(sessionId, const MessageQuery())
        .messages
        .lastWhere((message) => message.text == text);
    await engine.sessions.mutate(
      SessionMutation(
        sessionId: sessionId,
        requestId: 'rewind ${message.id}',
        change: RewindSession(message.id),
      ),
      by: Principal.owner,
    );
  }

  /// Asks for something that a helper begins with.
  Future<void> ask(String sessionId, String text) async {
    await engine.ask(sessionId, text);
    await engine.until(() => helpers.containsKey(text));
  }

  Map<String, String> statesIn(String sessionId) => {
    for (final helper in engine.subagents.of(sessionId))
      helper.goal: helper.status,
  };

  List<String> requestsWith(String text) => [
    for (final request in engine.llm.requests)
      if (!request.system.context.contains('You are a subagent') &&
          request.messages.last.text.contains(text))
        request.messages.last.text,
  ];

  test('a message that is taken back takes its helper along', () async {
    final chat = await engine.newSession();
    await ask(chat.id, 'Find trains');
    await ask(chat.id, 'Find hotels');
    await rewind(chat.id, 'Find hotels');
    // It has given its place back by now, for the next attempt.
    expect(statesIn(chat.id), {
      'Find trains': 'running',
      'Find hotels': 'interrupted',
    });
    expect(engine.host.leases.held, isNotEmpty);

    // Nobody hears of it, and what was asked before goes on.
    helpers['Find trains']!.complete();
    await engine.until(() => !engine.subagents.isAwaited(chat.id));
    await engine.settled();
    expect(requestsWith('Here is: Find trains'), hasLength(1));
    expect(requestsWith('Find hotels'), hasLength(1));
  });

  test('a result that waits to be read goes with its question', () async {
    final chat = await engine.newSession();
    await ask(chat.id, 'Find hotels');
    // The queue is held, as after a stop.
    engine.store.sessions.update(chat.id, {'queue_held': 1});
    helpers['Find hotels']!.complete();
    await engine.until(() => engine.store.admissions.open(chat.id).isNotEmpty);
    await rewind(chat.id, 'Find hotels');
    expect(engine.store.admissions.open(chat.id), isEmpty);
    expect(engine.subagents.isAwaited(chat.id), isFalse);
    // Nothing is left that could be held.
    final end = await engine.ask(chat.id, 'Hello');
    expect(end.text, 'ok');
    expect(requestsWith('Here is: Find hotels'), isEmpty);
  });

  test('one whose stop was cut off by the end of the app is stopped', () async {
    final home = newHome();
    engine = open(home: home);
    final chat = await engine.newSession();
    await ask(chat.id, 'Find hotels');
    final row = engine.store.subagents.of(chat.id).single;
    engine.store.subagents.markReported(row.id);
    final image = crashImage(home, 'image');

    helpers = {};
    engine = open(home: image, seed: 2);
    await engine.until(() => statesIn(chat.id)['Find hotels'] == 'interrupted');
    await engine.settled();
    expect(helpers, isEmpty);
  });

  group('the agent knows that a helper was stopped', () {
    const note = 'The user stopped the subagents below';

    test('with the next message and not before', () async {
      final chat = await engine.newSession();
      await ask(chat.id, 'Find hotels');
      expect(await engine.prompts.stopHelpers(chat.id), isTrue);
      await engine.settled();
      final asked = engine.llm.requests.length;
      expect(engine.transcript(chat.id).last, 'assistant: ok');

      await engine.ask(chat.id, 'What did it say?');
      expect(engine.llm.requests, hasLength(asked + 1));
      final told = engine.llm.requests.last.messages;
      expect(
        told.map((message) => message.text),
        contains(allOf(contains(note), contains('Task: Find hotels'))),
      );
      // A second stop has nothing to say.
      expect(await engine.prompts.stopHelpers(chat.id), isFalse);
      expect(
        engine.store.messages
            .history(chat.id)
            .where((row) => row.message.text.contains(note)),
        hasLength(1),
      );
    });

    test('with the turn that had started it', () async {
      final chat = await engine.newSession();
      await engine.submit(chat.id, 'Find hotels. Wait for them');
      await engine.until(() => helpers.isNotEmpty);
      await engine.prompts.interrupt(chat.id);
      await engine.settled();
      final rows = engine.store.messages.history(chat.id);
      expect(rows.last.message.text, contains(note));
      await engine.ask(chat.id, 'What did it say?');
      expect(engine.transcript(chat.id).last, 'assistant: ok');
    });

    test('and hears nothing when none was at work', () async {
      final chat = await engine.newSession();
      engine.llm.replies.add(FakeLlm.hang());
      await engine.submit(chat.id, 'Go');
      await engine.until(() => engine.llm.requests.isNotEmpty);
      await engine.prompts.interrupt(chat.id);
      await engine.settled();
      expect(
        engine.store.messages
            .history(chat.id)
            .where((row) => row.message.text.contains(note)),
        isEmpty,
      );
    });
  });
}
