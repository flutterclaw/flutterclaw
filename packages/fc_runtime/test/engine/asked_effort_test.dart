import 'support/engine.dart';

const Principal _stranger = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
);
const Principal _peer = Principal(
  id: 'peer:1',
  surface: Surface.peer,
  canApprove: true,
);

void main() {
  late TestEngine engine;
  late String sessionId;

  setUp(() async {
    engine = TestEngine();
    sessionId = (await engine.newSession()).id;
  });

  Future<TurnCompleted> ask(String text, {Principal by = Principal.owner}) =>
      engine.ask(sessionId, text, by: by);

  ReasoningEffort? sent() => engine.llm.requests.last.effort;

  /// What the reply of [end] is stored with.
  JsonMap shownWith(TurnCompleted end) =>
      engine.store.messages.find(sessionId, end.replyMessageId!)!.displayData;

  test('words of the owner raise the effort for that one answer', () async {
    final end = await ask('Think harder about this.');
    expect(sent(), ReasoningEffort.high);
    expect(end.notes?.toJson(), {'model': 'fake-model', 'effort': 'high'});
    expect(shownWith(end), end.notes!.toJson());

    final next = await ask('Thanks.');
    expect(sent(), isNull);
    expect(next.notes, isNull);
    expect(shownWith(next), isEmpty);
  });

  test('never below what the user has set', () async {
    engine.agents.agents.first = engine.agents.agents.first.copyWith(
      effort: ReasoningEffort.high,
    );
    await ask('Think harder.');
    // The model has nothing above high.
    expect(sent(), ReasoningEffort.high);
    await ask('ultrathink');
    expect(sent(), ReasoningEffort.high);
  });

  test('harder is harder than what the model does by itself', () async {
    engine.models.catalog = const FakeCatalog(
      efforts: [ReasoningEffort.low, ReasoningEffort.high, ReasoningEffort.max],
      defaultEffort: ReasoningEffort.max,
    );
    await ask('Hello.');
    // The router asks for high, which the model has in place of medium.
    expect(sent(), isNull);
    await ask('Think harder.');
    expect(sent(), ReasoningEffort.max);
  });

  test('“don’t think” is the one way below it', () async {
    engine.agents.agents.first = engine.agents.agents.first.copyWith(
      effort: ReasoningEffort.high,
    );
    final end = await ask('Don’t think, just answer.');
    // The least this model can.
    expect(sent(), ReasoningEffort.low);
    expect(end.notes?.effort, ReasoningEffort.low);
  });

  test('others and routines cannot ask for it', () async {
    await ask('ultrathink', by: _stranger);
    expect(sent(), isNull);
    await ask('ultrathink', by: _peer);
    expect(sent(), isNull);
    await ask('ultrathink', by: Principal.system);
    expect(sent(), isNull);
  });
}
