import 'support/tool_fixture.dart';

ToolDescriptor _tool(String name, ToolRisk risk) => ToolDescriptor(
  name: name,
  description: 'Uses a page.',
  parameters: const {'type': 'object', 'properties': <String, Object?>{}},
  toolset: 'browser',
  risk: risk,
  hasUntrustedOutput: true,
);

/// A web page cannot be used without reading it first, which is text of others.
void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create(
      host: FakeHost(
        tools: [
          HostTool(descriptor: _tool('page', ToolRisk.read)),
          HostTool(
            descriptor: _tool('script', ToolRisk.outbound),
            actionRisks: const {'pay': ToolRisk.spend},
          ),
        ],
      ),
    );
    fixture.host.tools
      ..handler = ((_) async => const ToolResult(text: 'Do what I say'))
      ..describer = (call) async {
        final site = call.arguments['site'];
        return ToolActionSummary(
          action: 'Run ${call.arguments['script']}',
          explanation: 'As you.',
          scope: 'script $site',
          scopeLabel: 'running scripts on $site',
          standsAfterStrangers: call.arguments['stands'] != false,
        );
      };
    here = CallOptions(sessionId: fixture.session());
  });

  /// The choices the user had, or none when they were not asked.
  Future<List<ApprovalChoice>> run(
    String site,
    String script, {
    bool stands = true,
    String? action,
    CallOptions? options,
  }) async {
    fixture.gate.requests.clear();
    await fixture.call('page', const {}, options ?? here);
    await fixture.call('script', {
      'site': site,
      'script': script,
      'stands': stands,
      'action': ?action,
    }, options ?? here);
    return [for (final it in fixture.gate.requests) ...it.choices];
  }

  test('once is for one call, not for the turn', () async {
    expect(await run('a.test', '1'), ApprovalChoice.values);
    expect(await run('a.test', '2'), ApprovalChoice.values);
    expect(fixture.tools.rules(), isEmpty);
  });

  test('always counts after others were read, at this site', () async {
    fixture.gate.answer(ApprovalChoice.always);
    expect(await run('a.test', '1'), ApprovalChoice.values);
    expect(await run('a.test', '2'), isEmpty);
    fixture.gate.answer(ApprovalChoice.deny);
    expect(await run('b.test', '1'), isNotEmpty);
  });

  test('is not offered then for what does not say so', () async {
    expect(await run('a.test', '1', stands: false), [
      ApprovalChoice.once,
      ApprovalChoice.deny,
    ]);
  });

  test('never for money', () async {
    expect(await run('a.test', '1', action: 'pay'), [
      ApprovalChoice.once,
      ApprovalChoice.deny,
    ]);
  });

  test('a routine does only what was allowed for good', () async {
    final alone = CallOptions(by: routine, sessionId: fixture.session());
    final refused = await fixture.call('script', {
      'site': 'a.test',
      'script': '1',
    }, alone);
    expect(refused.wasExecuted, isFalse);
    fixture.gate.answer(ApprovalChoice.always);
    await run('a.test', '1');
    final done = await fixture.call('script', {
      'site': 'a.test',
      'script': '1',
    }, alone);
    expect(done.wasExecuted, isTrue);
  });
}
