import 'dart:async';

import 'package:fc_runtime/src/engine/failed_helpers.dart';
import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

/// An agent that answers each failure of a helper by another attempt.
void main() {
  late TestEngine engine;

  /// The tasks that helpers were asked for, and the last result of the tool.
  late List<String> tasks;
  late String refused;

  /// The goals of each call, and when the agent stops trying by itself.
  late List<String> goals;
  late int patience;
  late bool Function(String goal) succeeds;

  setUp(() {
    tasks = [];
    refused = '';
    goals = ['Find it'];
    patience = 10;
    succeeds = (_) => false;
    engine = TestEngine(
      tools: [
        FakeTool(
          'delegate_task',
          toolset: 'planning',
          risk: ToolRisk.write,
          handler: (_, context) async {
            try {
              await engine.kernel.subagents.spawn([
                for (final goal in goals) SubagentTask(goal: goal),
              ], context);
            } on RuntimeRefusal catch (refusal) {
              refused = refusal.detail!;
              return ToolResult.error(refused);
            }
            return const ToolResult(text: 'started');
          },
        ),
      ],
      llm: FakeLlm(
        fallback: (request) {
          final last = request.messages.last;
          if (request.system.context.contains('You are a subagent')) {
            final goal = last.text.contains('Find it') ? 'Find it' : 'Help';
            tasks.add(goal);
            return succeeds(goal)
                ? FakeLlm.say('Here it is.')(request)
                : FakeLlm.fail(LlmFailure.contentPolicy)(request);
          }
          return last.role == LlmRole.user && patience-- > 0
              ? FakeLlm.callTool('delegate_task', {})(request)
              : FakeLlm.say('It does not work.')(request);
        },
      ),
    );
  });

  Future<void> ask(String sessionId, String text) async {
    await engine.ask(sessionId, text);
    await engine.until(() => !engine.subagents.isAwaited(sessionId));
    await engine.settled();
  }

  List<String> reportsIn(String sessionId) => [
    for (final row in engine.store.messages.history(sessionId))
      if (row.message.text.contains('Status: ')) row.message.text,
  ];

  test('starts no more after three in a row', () async {
    final chat = await engine.newSession();
    await ask(chat.id, 'Find it');
    expect(tasks, hasLength(FailedHelpers.most));
    expect(refused, contains('Three attempts in a row have failed.'));
    final reports = reportsIn(chat.id);
    expect(reports, hasLength(3));
    expect(
      [for (final report in reports) report.contains(refused)],
      [false, false, true],
    );
    expect(engine.transcript(chat.id).last, 'assistant: It does not work.');
  });

  test('may try again when somebody writes', () async {
    final chat = await engine.newSession();
    await ask(chat.id, 'Find it');
    tasks.clear();
    patience = 10;
    await ask(chat.id, 'Try once more');
    expect(tasks, hasLength(FailedHelpers.most));
  });

  test('several of one call that fail together count once', () async {
    goals = ['Find it', 'Find it', 'Find it'];
    patience = 2;
    final chat = await engine.newSession();
    await ask(chat.id, 'Find it');
    expect(refused, isEmpty);
    expect(tasks, hasLength(6));
  });

  test('one that succeeds sets the count back', () async {
    succeeds = (_) => tasks.length == 3;
    final chat = await engine.newSession();
    await ask(chat.id, 'Find it');
    // Two that failed, one that did not, and three that failed.
    expect(tasks, hasLength(6));
    expect(refused, isNotEmpty);
  });

  test('the count outlives the app', () async {
    final chat = await engine.newSession();
    patience = 2;
    await ask(chat.id, 'Find it');
    final count = FailedHelpers(engine.kernel);
    expect(count.areTooMany(chat.id), isFalse);
    final revision = engine.sessions.find(chat.id)!.revision;
    final row = engine.store.subagents.of(chat.id).first;
    // A second attempt to hand the same result over changes nothing.
    count.note(row);
    expect(count.areTooMany(chat.id), isFalse);
    expect(engine.sessions.find(chat.id)!.revision, revision);
    expect(
      engine.store.sessions.frame(chat.id).options.values,
      contains(hasLength(2)),
    );
  });
}
