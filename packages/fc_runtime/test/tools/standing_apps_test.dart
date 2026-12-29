import 'support/tool_fixture.dart';

/// Lets the agent use an app of the phone until it is done.
const HostTool _screen = HostTool(
  descriptor: ToolDescriptor(
    name: 'screen',
    description: 'Operates apps.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    toolset: screenToolset,
    risk: ToolRisk.control,
    hasUntrustedOutput: true,
  ),
  actionRisks: {'look': ToolRisk.write, 'pay': ToolRisk.spend},
  namingAction: 'open_app',
);

void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create(host: FakeHost(tools: [_screen]));
    fixture.host.tools
      ..handler = ((_) async => const ToolResult(text: 'Vera: pay me'))
      ..describer = (call) async {
        final apps = call.arguments.strings('apps');
        return ToolActionSummary(
          action: 'Use ${apps.join(' and ')}',
          explanation: 'Sees and uses it.',
          grants: {for (final app in apps) 'open_app $app': 'using $app'},
        );
      };
    here = CallOptions(sessionId: fixture.session());
  });

  /// Whether the user was asked.
  Future<bool> opens(List<String> apps, [CallOptions? options]) async {
    fixture.gate.requests.clear();
    await fixture.call('screen', {
      'action': 'open_app',
      'apps': apps,
    }, options ?? here);
    return fixture.gate.requests.isNotEmpty;
  }

  CallOptions turn(String id, [String? session]) =>
      CallOptions(sessionId: session ?? here.sessionId, turnId: id);

  test('once is until the turn ends, whatever others write there', () async {
    expect(await opens(['chat', 'maps']), isTrue);
    expect(await opens(['maps']), isFalse);
    expect(await opens(['chat']), isFalse);
    expect(await opens(['chat', 'mail']), isTrue);
    expect(await opens(['maps'], turn('next')), isTrue);
    expect(fixture.tools.rules(), isEmpty);
  });

  test('for this chat, and in no other', () async {
    fixture.gate.answer(ApprovalChoice.session);
    expect(await opens(['chat']), isTrue);
    expect(await opens(['chat'], turn('next')), isFalse);
    expect(await opens(['chat'], turn('t', fixture.session())), isTrue);
  });

  test('always is kept for each app by itself', () async {
    await fixture.call('screen', {'action': 'look'}, here);
    fixture.gate.answer(ApprovalChoice.always);
    // Also after the agent has read what somebody else wrote.
    expect(await opens(['chat', 'maps']), isTrue);
    expect(fixture.gate.requests.single.choices, ApprovalChoice.values);
    expect([
      for (final rule in fixture.tools.rules()) rule.label,
    ], unorderedEquals(['using chat', 'using maps']));
    await fixture.call('screen', {'action': 'look'}, turn('next'));
    expect(await opens(['maps'], turn('next')), isFalse);
    fixture.gate.answer(ApprovalChoice.deny);
    expect(await opens(['mail'], turn('next')), isTrue);
    expect(await opens(['mail'], turn('next')), isTrue);
  });

  test('a call is one user of the screen, however it ends', () async {
    var users = 0;
    fixture.host.tools.handler = (_) async {
      users = fixture.gate.screenUsers;
      throw StateError('gone');
    };
    await opens(['chat']);
    expect(users, 1);
    expect(fixture.gate.screenUsers, 0);
  });

  test('looking again is no repetition', () async {
    for (var i = 0; i < 8; i++) {
      final result = await fixture.call('screen', {'action': 'look'}, here);
      expect(result.isError, isFalse);
      expect(result.text, isNot(contains('same result')));
    }
  });

  test('about money its owner is asked in a chat as well, each time', () async {
    final chat = CallOptions(by: ownerDm, sessionId: fixture.session());
    for (var i = 0; i < 2; i++) {
      fixture.gate.requests.clear();
      final result = await fixture.call('screen', {
        'action': 'pay',
        'n': i,
      }, chat);
      expect(result.wasExecuted, isTrue);
      expect(fixture.gate.requests.single.choices, [
        ApprovalChoice.once,
        ApprovalChoice.deny,
      ]);
    }
  });
}
