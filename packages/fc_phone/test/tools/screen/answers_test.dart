import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// Runs against the real runtime: it must know the screen control by its
/// toolset.
void main() {
  test('who has the screen cannot allow anything in a messenger', () async {
    final phone = FakePhone();
    phone.apps.installed.add(const PhoneApp(id: 'com.chat', name: 'Chat'));
    phone.screen.view = const ScreenView(
      appId: 'com.chat',
      app: 'Chat',
      width: 1080,
      height: 2400,
      elements: [],
    );
    final tools = PhoneTools(phone, tools: [ScreenTool(pace: 0.001)]);
    final host = FakeHost(tools: tools.tools);
    host.tools
      ..handler = tools.run
      ..describer = tools.describe;
    final runtime = await TestRuntime.open(host: host, tearDown: addTearDown);
    addTearDown(() async {
      await tools.close();
      phone.dispose();
    });
    final interactions = runtime.runtime.interactions;
    runtime.runtime.tools.register(FakeTool('pay', risk: ToolRisk.outbound));
    const chat = Principal(
      id: 'telegram:7',
      surface: Surface.directMessage,
      canApprove: true,
    );
    const open = {'action': 'open_app', 'app': 'Chat', 'task': 'Read it'};
    runtime.model
      ..calls('screen', open)
      ..calls('pay')
      ..says('Done.');

    await runtime.submit('Go', by: chat);
    final first = await runtime.next<PromptOpened>();
    expect((first.prompt as ApprovalPrompt).isOnlyForApp, isFalse);
    await interactions.approve(first.prompt.id, ApprovalChoice.once, by: chat);

    final second = await runtime.next<PromptOpened>(
      (event) => event.prompt.id != first.prompt.id,
    );
    expect((second.prompt as ApprovalPrompt).isOnlyForApp, isTrue);
    await expectLater(
      interactions.approve(second.prompt.id, ApprovalChoice.once, by: chat),
      throwsA(isA<RuntimeRefusal>()),
    );
    expect(
      await interactions.approve(
        second.prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      ),
      AnswerStatus.resolved,
    );
  });
}
