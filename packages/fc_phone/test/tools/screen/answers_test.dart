import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// Runs against the real runtime: it must know the screen control by its
/// toolset.
void main() {
  Future<(TestRuntime, FakePhone)> open(PhoneApp app) async {
    final phone = FakePhone();
    phone.apps.installed.add(app);
    phone.screen.view = ScreenView(
      appId: app.id,
      app: app.name,
      width: 1080,
      height: 2400,
      elements: const [
        ScreenElement(id: 1, kind: 'text', x: 9, y: 9, text: 'Hello'),
      ],
    );
    final tools = PhoneTools(phone, tools: [ScreenTool()]);
    final host = FakeHost(tools: tools.tools);
    host.tools
      ..handler = tools.run
      ..describer = tools.describe
      ..onUserAsked = tools.userAsked;
    tools.screenReaches.listen((reach) => host.tools.screenReach = reach);
    final runtime = await TestRuntime.open(host: host, tearDown: addTearDown);
    addTearDown(() async {
      await tools.close();
      phone.dispose();
    });
    runtime.runtime.tools.register(FakeTool('pay', risk: ToolRisk.outbound));
    runtime.model
      ..calls('screen', {'action': 'open_app', 'app': app.name, 'task': 'Read'})
      ..calls('pay')
      ..calls('screen', {'action': 'look'})
      ..says('Done.');
    return (runtime, phone);
  }

  const chat = Principal(
    id: 'telegram:7',
    surface: Surface.directMessage,
    canApprove: true,
  );

  Future<ApprovalPrompt> next(TestRuntime runtime, [String? after]) async {
    final event = await runtime.next<PromptOpened>(
      (event) => event.prompt.id != after,
    );
    return event.prompt as ApprovalPrompt;
  }

  /// What the agent asks for while it operates [app].
  Future<(TestRuntime, FakePhone, ApprovalPrompt)> ask(PhoneApp app) async {
    final (runtime, phone) = await open(app);
    await runtime.submit('Go', by: chat);
    final first = await next(runtime);
    expect(first.isOnlyForApp, isFalse);
    await runtime.runtime.interactions.approve(
      first.id,
      ApprovalChoice.once,
      by: chat,
    );
    return (runtime, phone, await next(runtime, first.id));
  }

  test('the owner answers in a chat while nobody can reach it', () async {
    final (runtime, phone, prompt) = await ask(
      const PhoneApp(id: 'com.trails', name: 'Trails'),
    );
    expect(prompt.isOnlyForApp, isFalse);
    expect(prompt.typedCode, isNull);
    // The agent rests meanwhile, and the bar says so.
    expect(phone.screen.isUserAsked, isTrue);
    await runtime.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.once,
      by: chat,
    );
    final end = await runtime.next<TurnCompleted>();
    expect(end.text, 'Done.');
    expect(phone.screen.isUserAsked, isFalse);
  });

  test('a messenger makes a written answer need its code', () async {
    final (_, _, prompt) = await ask(
      const PhoneApp(id: 'org.telegram.messenger', name: 'Telegram'),
    );
    expect(prompt.isOnlyForApp, isFalse);
    expect(prompt.typedCode, isNotNull);
  });

  test('a browser leaves the answer to the app', () async {
    final (runtime, _, prompt) = await ask(
      const PhoneApp(id: 'com.x', name: 'Net', isBrowser: true),
    );
    expect(prompt.isOnlyForApp, isTrue);
    final interactions = runtime.runtime.interactions;
    await expectLater(
      interactions.approve(prompt.id, ApprovalChoice.once, by: chat),
      throwsA(isA<RuntimeRefusal>()),
    );
    expect(
      await interactions.approve(
        prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      ),
      AnswerStatus.resolved,
    );
  });
}
