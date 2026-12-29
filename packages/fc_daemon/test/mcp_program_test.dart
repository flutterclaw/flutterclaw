import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_daemon/src/headless/headless_host.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

/// A server that is a real program, through the real shell of a computer.
void main() {
  late Directory home;
  late HeadlessHost host;
  late LocalNode node;

  McpService mcp() => node.runtime.mcp;

  Future<void> open() async {
    host = HeadlessHost(
      secretsFile: '${home.path}/secrets.json',
      version: '2.0.0',
      hasShell: true,
    );
    node = await LocalNode.start(
      NodeOptions(home: '${home.path}/data', version: '2.0.0'),
      host: host,
    );
  }

  Future<void> close() async {
    await node.close(grace: Duration.zero);
    host.close();
  }

  setUp(() async {
    home = Directory.systemTemp.createTempSync('fc_program_');
    await open();
  });
  tearDown(() async {
    await close();
    home.deleteSync(recursive: true);
  });

  /// Completes when the server [name] has a state that [isMeant] knows.
  Future<McpServer> until(
    String name,
    bool Function(McpConnectionState state) isMeant,
  ) async {
    McpServer now() => mcp().servers.firstWhere((s) => s.name == name);
    if (isMeant(now().state)) return now();
    await node.runtime.events
        .where((_) => isMeant(now().state))
        .first
        .timeout(const Duration(seconds: 30));
    return now();
  }

  Future<McpServer> add() async {
    await mcp().saveProgram(
      McpServer.program(
        name: 'notes',
        program: McpProgram(
          command: Platform.resolvedExecutable,
          arguments: [File('test/support/notes_server.dart').absolute.path],
          variables: const {'NOTES_KEY'},
        ),
      ),
      values: const {'NOTES_KEY': 'the-key-of-the-notes'},
    );
    return until(
      'notes',
      (state) =>
          state == McpConnectionState.ready ||
          state == McpConnectionState.failed,
    );
  }

  test('runs, answers, and shows what it wrote without its secret', () async {
    final server = await add();
    expect(server.state, McpConnectionState.ready, reason: server.error);
    expect(server.toolCount, 1);
    expect(mcp().toolsFrom('notes').single.name, 'mcp_notes_keep');
    expect(
      await mcp().programOutput('notes'),
      allOf(contains('Started with [redacted]'), isNot(contains('the-key'))),
    );
    // Its home is its own, and goes with it.
    final own = Directory('${home.path}/services/notes');
    expect(own.existsSync(), isTrue);
    await mcp().remove('notes');
    expect(own.existsSync(), isFalse);
  });

  test('is known after a restart without being started', () async {
    await add();
    await close();
    await open();
    final server = mcp().servers.single;
    expect(server.state, McpConnectionState.ready);
    expect(server.toolCount, 1);
  });
}
