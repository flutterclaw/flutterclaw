import 'support/engine.dart';

void main() {
  test('a request says who has answered since the turn began', () async {
    final engine = TestEngine(tools: [FakeTool('look')]);
    engine.llm.replies
      ..add(FakeLlm.callTool('look', const {}))
      ..add(FakeLlm.say('Done.'));
    final session = await engine.newSession();
    await engine.ask(session.id, 'Look');
    expect(
      [for (final request in engine.llm.requests) request.answeredBy],
      [
        isEmpty,
        {fakeModel.provider},
      ],
    );
  });
}
