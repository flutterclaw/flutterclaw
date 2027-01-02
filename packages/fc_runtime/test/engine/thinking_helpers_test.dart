import 'support/engine.dart';
import 'support/long_chats.dart';
import 'support/thinking.dart';

void main() {
  test('a model that thinks first has room left for a summary and for the '
      'memory', () async {
    final engine = engineOf(
      summary: thinks(12000, FakeLlm.say(goodSummary)),
      review: thinks(
        6000,
        FakeLlm.callTools(const [
          ToolCallPart(id: 'm1', name: 'memory', argumentsJson: '{}'),
        ]),
      ),
      tools: [FakeTool('memory')],
    );
    final session = await engine.newSession();
    engine.talk(session.id, 26);
    await engine.ask(session.id, 'And now?');
    expect(engine.summaries, 1);
    expect(engine.lastMessages.first, contains('Lisbon in May.'));
    expect(engine.toolBox.contexts.single.principal, Principal.system);
    for (final purpose in [LlmPurpose.compaction, LlmPurpose.memoryReview]) {
      expect(engine.asked(purpose).single.effort, ReasoningEffort.low);
    }
  });

  group('a model of which nobody knew', () {
    TestEngine unknown(ScriptedReply summary) {
      final engine = engineOf(summary: summary);
      engine.models.catalog = const FakeCatalog(
        contextWindow: 32000,
        efforts: [],
      );
      return engine;
    }

    test('that it thinks is asked once more', () async {
      final engine = unknown(thinks(12000, FakeLlm.say(goodSummary)));
      final session = await engine.newSession();
      engine.talk(session.id, 26);
      await engine.ask(session.id, 'And now?');
      expect(engine.summaries, 2);
      expect(engine.lastMessages.first, contains('Lisbon in May.'));
    });

    test('that it never comes to an end is not asked for ever', () async {
      final engine = unknown(thinks(1 << 40, FakeLlm.say(goodSummary)));
      final session = await engine.newSession();
      engine.talk(session.id, 26);
      final end = await engine.ask(session.id, 'And now?');
      expect(end.status, TurnStatus.complete);
      expect(engine.summaries, 2);
      expect(engine.count<SessionMutated>(), 0);
    });
  });

  test('a model that does not think gets no more room than its answer '
      'needs', () async {
    final engine = engineOf(tools: [FakeTool('memory')]);
    engine.models.catalog = const FakeCatalog(
      contextWindow: 32000,
      efforts: [],
    );
    final session = await engine.newSession();
    engine.talk(session.id, 26);
    await engine.ask(session.id, 'And now?');
    expect(engine.asked(LlmPurpose.memoryReview).single.maxOutputTokens, 2000);
  });
}
