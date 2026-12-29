import 'package:fc_runtime/src/kernel/ports.dart';

import 'support/engine.dart';

const Principal _chat = Principal(
  id: 'telegram:1',
  surface: Surface.directMessage,
  canApprove: true,
);

const Principal _browser = Principal(
  id: 'client:1',
  surface: Surface.client,
  canApprove: true,
);

/// Something that the user can only finish in the app, such as signing in on a
/// page, while the app is not on the screen.
void main() {
  late TestEngine engine;
  late Future<ApprovalDecision> decision;

  setUp(() {
    engine = TestEngine()..host.update(isForeground: false);
    final tool = FakeTool('page', risk: ToolRisk.write);
    decision = engine.interactions.askApproval(
      ToolContext(
        agentId: 'default',
        sessionId: null,
        turnId: 't',
        callId: 'c',
        principal: _chat,
        workspace: '/',
        cancel: CancelToken(),
      ),
      tool: tool.descriptor,
      action: tool.describe(const {}, const Phrases()),
      risk: ToolRisk.write,
      choices: const [],
      goesOnInApp: true,
    );
  });

  Future<AnswerStatus> answer(ApprovalChoice choice, Principal by) => engine
      .interactions
      .approve(engine.interactions.open().single.id, choice, by: by);

  test('nobody can allow it from elsewhere', () async {
    await engine.until(() => engine.interactions.open().isNotEmpty);
    for (final by in [_chat, Principal.owner]) {
      await expectLater(
        answer(ApprovalChoice.once, by),
        throwsA(
          isA<RuntimeRefusal>().having(
            (refusal) => refusal.reason,
            'reason',
            RefusalReason.permissionDenied,
          ),
        ),
      );
    }
    engine.host.update(isForeground: true);
    await answer(ApprovalChoice.once, Principal.owner);
    expect((await decision).isAllowed, isTrue);
  });

  test('a chat can refuse it', () async {
    await engine.until(() => engine.interactions.open().isNotEmpty);
    await answer(ApprovalChoice.deny, _chat);
    expect((await decision).isAllowed, isFalse);
  });

  test('what is decided on the phone is allowed nowhere else', () async {
    for (final by in [_chat, _browser, Principal.owner]) {
      final tool = FakeTool('screen', risk: ToolRisk.control);
      final asked = engine.interactions.askApproval(
        ToolContext(
          agentId: 'default',
          sessionId: null,
          turnId: 't',
          callId: 'on phone ${by.id}',
          principal: by,
          workspace: '/',
          cancel: CancelToken(),
        ),
        tool: tool.descriptor,
        action: const ToolActionSummary(
          action: 'Use the bank',
          explanation: 'It is about money.',
          isDecidedOnPhone: true,
        ),
        risk: ToolRisk.control,
        choices: const [ApprovalChoice.once, ApprovalChoice.deny],
      );
      ApprovalPrompt? open() => engine.interactions
          .open()
          .whereType<ApprovalPrompt>()
          .where((prompt) => prompt.isDecidedOnPhone)
          .firstOrNull;
      await engine.until(() => open() != null);
      expect(open()!.canBeAllowedInChats, isFalse);
      if (by == Principal.owner) {
        await engine.interactions.approve(
          open()!.id,
          ApprovalChoice.once,
          by: by,
        );
        expect((await asked).isAllowed, isTrue);
        continue;
      }
      await expectLater(
        engine.interactions.approve(open()!.id, ApprovalChoice.once, by: by),
        throwsA(isA<RuntimeRefusal>()),
      );
      await engine.interactions.approve(
        open()!.id,
        ApprovalChoice.deny,
        by: by,
      );
      expect((await asked).isAllowed, isFalse);
    }
  });
}
