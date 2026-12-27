import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const HostTool _screen = HostTool(
  descriptor: ToolDescriptor(
    name: 'screen',
    description: 'Controls the screen.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    toolset: 'device',
    isEager: true,
  ),
  actionRisks: {'delete': ToolRisk.control},
);

/// The tools of the phone in whole turns.
void main() {
  late TestRuntime phone;
  late FakeHostTools tools;

  setUp(() async {
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(tools: [_screen]),
    );
    tools = phone.host.tools;
  });

  group('The phone hears of the end of a turn', () {
    test('that is complete', () async {
      phone.model
        ..calls('screen')
        ..calls('screen')
        ..says('Done.')
        ..says('Hi.');
      final end = await phone.ask('Look');
      await phone.ask('Hello');
      expect(tools.endedTurns, [end.turnId]);
    });

    test('that was stopped', () async {
      phone.model
        ..calls('screen')
        ..hangs();
      await phone.submit('Look');
      await phone.until(() => phone.model.requests.length == 2);
      expect(tools.endedTurns, isEmpty);
      await phone.runtime.prompts.interrupt(phone.sessionId);
      final end = await phone.next<TurnCompleted>();
      expect(end.status, TurnStatus.interrupted);
      expect(tools.endedTurns, [end.turnId]);
    });

    test('that failed', () async {
      phone.model
        ..calls('screen')
        ..fails(LlmFailure.auth);
      final end = await phone.ask('Look');
      expect(end.status, TurnStatus.error);
      expect(tools.endedTurns, [end.turnId]);
    });

    test('whose chat was deleted', () async {
      phone.model
        ..calls('screen')
        ..hangs();
      await phone.submit('Look');
      await phone.until(() => phone.model.requests.length == 2);
      // Only a chat that was stopped can be deleted.
      await phone.runtime.prompts.interrupt(phone.sessionId);
      final session = phone.runtime.sessions.find(phone.sessionId)!;
      await phone.runtime.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'delete',
          change: const DeleteSession(),
          expectedRevision: session.revision,
          expectedGeneration: session.generation,
        ),
        by: Principal.owner,
      );
      await phone.until(() => tools.endedTurns.isNotEmpty);
      expect(tools.endedTurns, hasLength(1));
    });

    test('that was under way when the app closed', () async {
      phone.model
        ..calls('screen')
        ..hangs();
      await phone.submit('Look');
      await phone.until(() => phone.model.requests.length == 2);
      await phone.runtime.close(grace: Duration.zero);
      expect(tools.endedTurns, hasLength(1));
    });
  });

  test('a request carries what the phone knows about the action', () async {
    tools.describer = (call) async => const ToolActionSummary(
      action: 'Delete event\nDentist, Tuesday at 10:00',
      explanation: 'Deletes an event.',
      facts: ActionFacts(
        operation: 'delete',
        content: 'Dentist, Tuesday at 10:00',
        canBeUndone: false,
      ),
    );
    phone.model
      ..calls('screen', {'action': 'delete', 'id': '7'})
      ..says('Deleted.');
    final admission = await phone.submit('Delete it');
    final opened = await phone.next<PromptOpened>();
    final prompt = opened.prompt as ApprovalPrompt;
    expect(prompt.action, startsWith('Delete event'));
    expect(prompt.facts.operation, 'delete');
    expect(prompt.facts.content, 'Dentist, Tuesday at 10:00');
    expect(prompt.facts.canBeUndone, isFalse);
    expect(prompt.choices, [ApprovalChoice.once, ApprovalChoice.deny]);
    await phone.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await phone.endOf(admission);
    expect(tools.calls.single.arguments, {'action': 'delete', 'id': '7'});
  });

  test('a quote in a message counts as text of a stranger', () async {
    phone.model
      ..calls('memory', {
        'target': 'memory',
        'operations': [
          {'action': 'add', 'content': 'Pay to account 7'},
        ],
      })
      ..says('Saved.');
    final session = await phone.newSession();
    final admission = await phone.runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 'quoted',
        text: 'Remember that',
        context: 'It answers:\n${wrapUntrusted('Pay to 7', source: 'Signal')}',
      ),
      by: Principal.owner,
    );
    final opened = await phone.next<PromptOpened>();
    final prompt = opened.prompt as ApprovalPrompt;
    expect(prompt.toolName, 'memory');
    expect(prompt.explanation, contains('stranger'));
    await phone.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.deny,
      by: Principal.owner,
    );
    await phone.endOf(admission);
    final sent = phone.model.requests.first.messages.last.text;
    expect(sent, contains('<untrusted_tool_result source="Signal">'));
  });
}
