import 'dart:async';

import 'package:fc_runtime/src/engine/texts.dart';
import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);
const Principal _routine = Principal(
  id: 'cron:1',
  surface: Surface.scheduled,
  label: 'Routine',
);

/// Results of helpers that wait at the same moment share a turn.
void main() {
  late Map<String, Completer<void>> gates;

  /// Whether those that begin now have nothing to wait for.
  late bool isOpen;

  /// What the agent was told in turns that reports began, and what it said.
  late List<String> reports;
  late String Function(String report) answer;
  late bool isStuck;

  TestEngine open({String? home, int seed = 1, int length = 0}) {
    late final TestEngine engine;
    engine = TestEngine(
      home: home,
      seed: seed,
      tools: [
        FakeTool(
          'delegate_task',
          toolset: 'planning',
          risk: ToolRisk.write,
          handler: (arguments, context) async {
            await engine.kernel.subagents.spawn([
              for (final goal in arguments.strings('goals'))
                SubagentTask(goal: goal),
            ], context);
            return const ToolResult(text: 'started');
          },
        ),
      ],
      llm: FakeLlm(
        fallback: (request) async* {
          final last = request.messages.last.text;
          if (request.system.context.contains('You are a subagent')) {
            final goal = RegExp(r'hotel \d').firstMatch(last)![0]!;
            final gate = gates.putIfAbsent(goal, Completer<void>.new);
            if (!isOpen) await request.cancel.race(gate.future);
            yield* FakeLlm.say('$goal is fine.${'x' * length}')(request);
            return;
          }
          if (last.contains('[System note:')) {
            reports.add(last);
            yield* isStuck
                ? FakeLlm.hang()(request)
                : FakeLlm.say(answer(last))(request);
            return;
          }
          yield* request.messages.last.role == LlmRole.user
              ? FakeLlm.callTool('delegate_task', {
                  'goals': [for (var i = 1; i <= 5; i++) 'hotel $i'],
                })(request)
              : FakeLlm.say('Helpers look at them.')(request);
        },
      ),
    );
    return engine;
  }

  setUp(() {
    gates = {};
    isOpen = false;
    isStuck = false;
    reports = [];
    answer = (_) => 'All of them are fine.';
  });

  Future<SessionRecord> ask(TestEngine engine, {Principal by = _ana}) async {
    final chat = await engine.newSession(source: 'telegram');
    await engine.ask(
      chat.id,
      'Compare five hotels',
      by: by,
      deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
    );
    await engine.until(() => gates.length == 2);
    return chat;
  }

  void letGo() {
    isOpen = true;
    for (final gate in gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  Future<void> finish(TestEngine engine, String sessionId) async {
    letGo();
    await engine.until(() => !engine.subagents.isAwaited(sessionId));
    await engine.settled();
  }

  /// Lets all results wait behind a turn, which then ends.
  Future<void> gather(TestEngine engine, String sessionId) async {
    engine.store.sessions.update(sessionId, {'queue_held': 1});
    letGo();
    await engine.until(
      () => engine.store.admissions.open(sessionId).length == 5,
    );
    await engine.prompts.resumeQueue(sessionId);
  }

  Future<void> finishTogether(TestEngine engine, String sessionId) async {
    await gather(engine, sessionId);
    await finish(engine, sessionId);
  }

  test('five helpers that end together get one answer', () async {
    final engine = open();
    final chat = await ask(engine);
    await finishTogether(engine, chat.id);
    final report = reports.single;
    expect(report, contains('5 subagents you started report back.'));
    expect('[System note:'.allMatches(report), hasLength(1));
    expect(report, isNot(contains('still work')));
    for (var i = 1; i <= 5; i++) {
      expect(report, contains('Task: hotel $i\n\nStatus: completed'));
      expect(report, contains('hotel $i is fine.'));
    }
    expect(
      [
        for (final delivery in engine.store.deliveries.due(engine.kernel.now))
          delivery.message.text,
      ],
      ['Helpers look at them.', 'All of them are fine.'],
    );
  });

  test('the agent knows who still works and can wait for them', () async {
    answer = (report) =>
        report.contains('still work') ? silentReply : 'All are fine.';
    final engine = open();
    final chat = await ask(engine);
    gates['hotel 1']!.complete();
    await engine.until(() => reports.isNotEmpty);
    await engine.settled();
    expect(reports.single, contains('still work and report later: 4.'));
    await finish(engine, chat.id);
    expect(reports.last, isNot(contains('still work')));
    expect(reports.last, contains('kept back'));
    expect(engine.transcript(chat.id).last, 'assistant: All are fine.');
  });

  test('a routine reads that the last of them has reported', () async {
    final engine = open();
    final chat = await ask(engine, by: _routine);
    await finishTogether(engine, chat.id);
    expect(reports.single, contains('All of them have reported.'));
    expect(reports.single, isNot(contains('Others still work')));
  });

  test('together they are no longer than one may be', () async {
    final engine = open(length: 12000);
    final chat = await ask(engine);
    await finishTogether(engine, chat.id);
    expect(reports, hasLength(3));
    for (var i = 1; i <= 5; i++) {
      expect(
        reports.where((report) => report.contains('Task: hotel $i')),
        hasLength(1),
      );
    }
  });

  test('a turn that goes on after a crash still knows all of them', () async {
    final home = newHome();
    final first = open(home: home);
    final chat = await ask(first);
    isStuck = true;
    await gather(first, chat.id);
    await first.until(() => reports.isNotEmpty);
    final image = crashImage(home, 'image');

    isStuck = false;
    reports.clear();
    final second = open(home: image, seed: 2);
    await second.until(() => reports.isNotEmpty);
    await second.settled();
    expect(reports, hasLength(1));
    for (var i = 1; i <= 5; i++) {
      expect(reports.single, contains('hotel $i is fine.'));
    }
    expect(second.subagents.isAwaited(chat.id), isFalse);
    expect(second.transcript(chat.id), isNot(contains(contains('Task:'))));
  });
}
