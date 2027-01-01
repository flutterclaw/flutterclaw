import 'package:fc_runtime/src/engine/texts.dart';

import 'support/engine.dart';

/// Calls `step` until the last call of the turn, and then says [end].
ScriptedReply _worker(
  Object? Function(int call) argument, {
  required bool Function(String last) isOver,
  String end = 'This is how far I got.',
  String tool = 'step',
}) {
  var calls = 0;
  return (request) => isOver(request.messages.last.text)
      ? FakeLlm.say(end)(request)
      : FakeLlm.callTool(tool, {'n': argument(++calls)}, id: 'call_$calls')(
          request,
        );
}

void main() {
  FakeTool step(String Function(JsonMap arguments) result) => FakeTool(
    'step',
    handler: (arguments, context) async => ToolResult(text: result(arguments)),
  );

  test('a task that gets somewhere has 120 steps', () async {
    final engine = TestEngine(
      tools: [step((arguments) => 'Page ${arguments['n']}')],
      llm: FakeLlm(
        fallback: _worker((n) => n, isOver: (last) => last == Nudge.callLimit),
      ),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Read the whole book');
    expect(end.text, 'This is how far I got.');
    // The last one is not for tools any more.
    expect(engine.llm.requests, hasLength(121));
  });

  test('one that only repeats itself ends early and says so', () async {
    final engine = TestEngine(
      tools: [step((_) => 'Nothing found')],
      llm: FakeLlm(
        fallback: _worker(
          // Two calls in turns, so that no two in a row are the same.
          (n) => n.isEven,
          isOver: (last) => last == Nudge.goingInCircles,
        ),
      ),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Find it');
    expect(end.status, TurnStatus.complete);
    expect(end.text, 'This is how far I got.');
    expect(engine.llm.requests, hasLength(2 + 8 + 1));
  });

  test(
    'failures count as repetition, and something new begins again',
    () async {
      var calls = 0;
      final engine = TestEngine(
        tools: [
          FakeTool(
            'step',
            handler: (arguments, context) async => ++calls % 7 == 0
                ? ToolResult(text: 'Found $calls')
                : ToolResult.error('Not there: $calls'),
          ),
        ],
        llm: FakeLlm(
          fallback: _worker((n) => n, isOver: (last) => calls >= 40),
        ),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Find it');
      expect(calls, 40);
    },
  );

  test('commands may fail one after the other while each is new', () async {
    Future<int> callsOf(Object? Function(int call) argument) async {
      var calls = 0;
      final engine = TestEngine(
        tools: [
          FakeTool(
            'terminal',
            handler: (arguments, context) async {
              calls++;
              return const ToolResult.error('[Exit code 2]');
            },
          ),
        ],
        llm: FakeLlm(
          fallback: _worker(
            argument,
            tool: 'terminal',
            isOver: (last) => last == Nudge.goingInCircles,
          ),
        ),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Repair the build');
      return calls;
    }

    // The same again is no progress, and even new failures end at some time.
    expect(await callsOf((n) => n.isEven), 2 + 8);
    expect(await callsOf((n) => n), 20 + 8);
  });

  test('a turn that ended early without an answer says why', () async {
    final engine = TestEngine(
      tools: [step((_) => 'Nothing found')],
      llm: FakeLlm(
        fallback: _worker(
          (n) => n.isEven,
          isOver: (last) => last == Nudge.goingInCircles,
          end: '',
        ),
      ),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Find it');
    expect(end.status, TurnStatus.error);
    expect(end.failure?.message, contains('only repeated itself'));
  });
}
