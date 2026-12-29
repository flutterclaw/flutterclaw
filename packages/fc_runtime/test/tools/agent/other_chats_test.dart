import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// One agent reads the conversations of another.
void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    await phone.runtime.agents.create(const AgentDraft(name: 'Gardener'));
    phone.model.says('Noted.');
    final session = await phone.newSession(agentId: 'gardener');
    await phone.ask('The fence gets green', sessionId: session.id);
  });

  void search(Map<String, Object?> arguments) => phone.model
    ..calls('tool_call', {
      'calls': [
        {'name': 'session_search', 'arguments': arguments},
      ],
    })
    ..says('There.');

  String result() => phone.model.requests.last.messages
      .expand((message) => message.parts)
      .whereType<ToolResultPart>()
      .last
      .parts
      .whereType<TextPart>()
      .first
      .text;

  test('when the user agrees', () async {
    search({'query': 'fence', 'agent': 'Gardener'});
    final session = await phone.newSession();
    final asked = await phone.submit(
      'What did I tell the gardener?',
      sessionId: session.id,
    );
    await phone.until(() => phone.runtime.interactions.open().isNotEmpty);
    final card = phone.runtime.interactions.open().single as ApprovalPrompt;
    expect(card.action, 'Agent: Gardener\nfence');
    expect(card.risk, ToolRisk.readPrivate);
    await phone.runtime.interactions.approve(
      card.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await phone.endOf(asked);
    expect(result(), contains('gets green'));
  });

  test('and not without naming it', () async {
    final other = phone.sessionId;
    search({'session_id': other});
    final session = await phone.newSession();
    await phone.ask('Look', sessionId: session.id);
    expect(result(), contains('There is no conversation'));
  });

  test('never from a messenger', () async {
    const owner = Principal(
      id: 'telegram:7',
      surface: Surface.directMessage,
      canApprove: true,
    );
    search({'query': 'fence', 'agent': 'Gardener'});
    final session = await phone.newSession(source: 'telegram', by: owner);
    await phone.ask('Look', sessionId: session.id, by: owner);
    expect(result(), contains('only be read when the owner'));
  });

  test('is not needed to know what this one costs', () async {
    search({'status': true});
    final session = await phone.newSession();
    await phone.ask('What has this cost?', sessionId: session.id);
    expect(
      result(),
      allOf(contains(session.id), contains('last_30_days_of_all_agents')),
    );
    expect(phone.runtime.interactions.open(), isEmpty);
  });
}
