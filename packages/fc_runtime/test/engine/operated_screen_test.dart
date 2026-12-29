import 'package:fc_runtime/src/engine/tied_hands.dart';
import 'package:fc_runtime/testing.dart';

import 'support/engine.dart';

const Principal _chat = Principal(
  id: 'telegram:1',
  surface: Surface.directMessage,
  canApprove: true,
  canAdminister: true,
);
const Principal _browser = Principal(
  id: 'client:1',
  surface: Surface.client,
  canApprove: true,
  canAdminister: true,
  isOnThisPhone: true,
);
const Principal _desktop = Principal(
  id: 'client:2',
  surface: Surface.client,
  canApprove: true,
  canAdminister: true,
);

/// An agent operates apps on the phone, and somebody has to allow something.
void main() {
  late TestEngine engine;

  setUp(() {
    engine = TestEngine(
      tools: [FakeTool('contacts', risk: ToolRisk.readPrivate)],
      llm: FakeLlm(
        replies: [FakeLlm.callTool('contacts', {}), FakeLlm.say('Done.')],
      ),
    );
  });

  FakeHostTools phone() => engine.host.tools as FakeHostTools;

  Future<ApprovalPrompt> ask() async {
    final session = await engine.newSession();
    await engine.submit(session.id, 'Who is Ben?');
    await engine.until(() => engine.interactions.open().isNotEmpty);
    return engine.interactions.open().single as ApprovalPrompt;
  }

  Future<AnswerStatus> allow(ApprovalPrompt prompt, Principal by) =>
      engine.interactions.approve(prompt.id, ApprovalChoice.once, by: by);

  final isRefused = throwsA(
    isA<RuntimeRefusal>().having(
      (refusal) => refusal.reason,
      'reason',
      RefusalReason.permissionDenied,
    ),
  );

  test('old pictures of the screen leave together, and seldom', () async {
    var pictures = 0;
    FakeTool camera(String name, String toolset) => FakeTool(
      name,
      toolset: toolset,
      handler: (_, _) async => ToolResult(
        text: 'seen',
        media: [
          MediaPart(
            mimeType: 'image/png',
            blob: BlobRef(
              path: '/data/${++pictures}',
              sha256: '$pictures'.padLeft(3, '0'),
              bytes: 9,
            ),
          ),
        ],
      ),
    );
    engine = TestEngine(
      tools: [camera('screen', screenToolset), camera('camera', 'files')],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('camera', {}, id: 'c'),
          for (var i = 0; i < 13; i++)
            FakeLlm.callTool('screen', {'step': i}, id: 's$i'),
          FakeLlm.say('Done.'),
        ],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    final sent = [
      for (final request in engine.llm.requests)
        if (request.messages.last.role == LlmRole.tool)
          request.messages
              .expand((message) => message.parts)
              .whereType<ToolResultPart>()
              .expand((result) => result.parts)
              .whereType<MediaPart>()
              .length,
    ];
    // The first one is of another tool, and what is on it is still true.
    expect(sent, [1, 2, 3, 4, 5, 6, 7, 3, 4, 5, 6, 7, 3, 4]);
  });

  test('where no agent can be reached, everybody answers as ever', () async {
    final prompt = await ask();
    expect(prompt.isOnlyForApp, isFalse);
    expect(prompt.typedCode, isNull);
    expect(engine.interactions.mayAdminister(_chat), isTrue);
    expect(await allow(prompt, _chat), AnswerStatus.resolved);
  });

  test('with a messenger, a chat answers with a code', () async {
    phone().screenReach = ScreenReach.chats;
    final prompt = await ask();
    expect(prompt.isOnlyForApp, isFalse);
    expect(prompt.typedCode, matches(r'^\d{4}$'));
    expect(engine.interactions.mayAdminister(_chat), isFalse);
    expect(engine.interactions.mayAdminister(_browser), isTrue);
    expect(await allow(prompt, _chat), AnswerStatus.resolved);
  });

  test('with a browser, nobody on this phone but the app', () async {
    phone().screenReach = ScreenReach.programs;
    final prompt = await ask();
    expect(prompt.isOnlyForApp, isTrue);
    for (final by in [_chat, _browser]) {
      await expectLater(allow(prompt, by), isRefused);
      expect(engine.interactions.mayAdminister(by), isFalse);
    }
    // What the agent prepared there may still be on its way.
    phone().screenReach = ScreenReach.nobody;
    await expectLater(allow(prompt, _browser), isRefused);
    expect(await allow(prompt, _desktop), AnswerStatus.resolved);
  });

  group('while something is asked', () {
    test('nobody touches the screen, and the phone knows', () async {
      final prompt = await ask();
      await engine.until(() => phone().isUserAsked);
      void Function()? letGo;
      final taken = engine.interactions
          .takeScreen(CancelToken())
          .then((done) => letGo = done);
      await pumpEventQueue();
      expect(letGo, isNull);
      await allow(prompt, _desktop);
      await taken;
      expect(letGo, isNotNull);
      expect(phone().isUserAsked, isFalse);
    });

    test('a touch that has begun ends first', () async {
      final letGo = await engine.interactions.takeScreen(CancelToken());
      final session = await engine.newSession();
      await engine.submit(session.id, 'Who is Ben?');
      await engine.until(() => phone().isUserAsked);
      await pumpEventQueue();
      expect(engine.interactions.open(), isEmpty);
      letGo();
      letGo();
      await engine.until(() => engine.interactions.open().isNotEmpty);
    });

    test('one that waits for its screen can be stopped', () async {
      await ask();
      final cancel = CancelToken();
      final taken = engine.interactions.takeScreen(cancel);
      cancel.cancel('stop');
      await expectLater(taken, throwsA(isA<CancelledException>()));
    });
  });

  test('a tool that keeps the screen does not hold up a question', () async {
    final hands = TiedHands(phone, patience: const Duration(milliseconds: 10));
    await hands.take(CancelToken());
    expect(await hands.tie(CancelToken()), isFalse);
    hands.untie();
  });
}
