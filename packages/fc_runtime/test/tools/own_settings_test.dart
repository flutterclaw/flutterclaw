import 'dart:io';

import 'support/tool_fixture.dart';

/// Words in the names of arguments and in their values, at any depth.
Iterable<String> namesIn(Object? schema) sync* {
  if (schema is List) yield* schema.expand(namesIn);
  if (schema is! Map) return;
  for (final MapEntry(:key, :value) in schema.entries) {
    if (key == 'properties') yield* (value as Map).keys.cast<String>();
    if (key == 'enum') yield* (value as List).map((it) => '$it');
    yield* namesIn(value);
  }
}

/// The agent must not be able to give itself more tools, or to open the phone
/// for others.
void main() {
  late ToolFixture fixture;
  late CallOptions options;

  setUp(() async {
    fixture = ToolFixture.create(host: FakeHost(shell: FakeShell()));
    // The owner is never asked, so nothing but the tools themselves is left.
    fixture.agent = fixture.agent.withMode(ApprovalMode.off);
    options = CallOptions(sessionId: fixture.session());
    await fixture.configure({
      'gateway': {'lan': false},
    });
  });

  // `mcp_manage` always asks, which its own test says.
  test('no other tool has a word for servers, clients or settings', () {
    final settings = RegExp('mcp|gateway|config|setting|pairing|origin|_token');
    for (final tool in fixture.tools.offer(fixture.agent, by: owner)) {
      if (tool.name == 'mcp_manage') continue;
      expect(
        [tool.name, ...namesIn(tool.parameters)].where(settings.hasMatch),
        isEmpty,
        reason: tool.name,
      );
    }
  });

  test('tools for files cannot write the configuration', () async {
    final config = File('${fixture.kernel.home}/config.json');
    final before = config.readAsStringSync();
    for (final path in [config.path, '../home/config.json']) {
      for (final (name, arguments) in [
        ('write_file', {'path': path, 'content': '{"mcp_servers": {}}'}),
        ('patch', {'path': path, 'old_string': 'false', 'new_string': 'true'}),
      ]) {
        final result = await fixture.call(name, arguments, options);
        expect(result.isError, isTrue, reason: '$name $path');
        expect(config.readAsStringSync(), before, reason: '$name $path');
      }
    }
    expect(fixture.mcp.servers, isEmpty);
  });
}
