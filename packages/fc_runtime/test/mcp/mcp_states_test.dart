import 'package:fc_runtime/src/mcp/mcp.dart';

import '../tools/support/tool_fixture.dart';
import 'fake_mcp_server.dart';
import 'fake_sign_in.dart';

/// What the app says about a server before it was asked anything since a start.
void main() {
  late ToolFixture fixture;
  late FakeMcpServer server;
  late Uri url;

  setUp(() async {
    fixture = ToolFixture.create();
    server = await FakeMcpServer.start('2025-11-25');
    url = server.url;
  });

  Future<McpServer> add({String? credential}) => fixture.mcp.save(
    McpServer(name: 'fake', url: url),
    credential: credential,
  );

  Future<McpServer> afterRestart() async {
    final asked = server.seen.length;
    final again = LocalMcp(fixture.kernel, givenHttp: testHttp());
    addTearDown(again.stop);
    final now = again.servers.single;
    expect(server.seen, hasLength(asked));
    return now;
  }

  test('a server that answered last time is connected', () async {
    await add();
    final now = await afterRestart();
    expect(now.state, McpConnectionState.ready);
    expect(now.toolCount, 1);
  });

  test('a server that never answered is not', () async {
    await server.close();
    expect((await add()).state, McpConnectionState.failed);
    expect((await afterRestart()).state, McpConnectionState.off);
  });

  test('a server that is turned off is off', () async {
    final saved = await add();
    await fixture.mcp.save(saved.copyWith(isEnabled: false));
    expect((await afterRestart()).state, McpConnectionState.off);
  });

  test('a server that wanted a key still wants it', () async {
    server.token = 'key-0001';
    expect((await add(credential: 'key-0001')).state, McpConnectionState.ready);
    server.token = 'key-0002';
    final here = CallOptions(sessionId: fixture.session());
    await fixture.call('mcp_fake_echo', {}, here);
    expect((await afterRestart()).state, McpConnectionState.needsLogin);
    await add(credential: 'key-0002');
    expect((await afterRestart()).state, McpConnectionState.ready);
  });

  test('a key that was deleted is missed, also without a network', () async {
    server.token = 'key-0001';
    await add(credential: 'key-0001');
    await server.close();
    await fixture.mcp.removeCredential('fake');
    expect((await afterRestart()).state, McpConnectionState.needsLogin);
    // A new one counts, though nobody could try it.
    await add(credential: 'key-0002');
    expect((await afterRestart()).state, McpConnectionState.ready);
  });

  test('a sign-in that has ended is missed', () async {
    final service = FakeSignIn(server);
    url = server.url;
    final started = await fixture.mcp.startSignIn(
      McpServer(name: 'fake', url: url),
    );
    final done = fixture.mcp.finishSignIn(started.id);
    await service.agree(started.page);
    expect((await done).state, McpConnectionState.ready);
    expect((await afterRestart()).state, McpConnectionState.ready);
    service
      ..refresh = null
      ..expireToken();
    final here = CallOptions(sessionId: fixture.session());
    await fixture.call('mcp_fake_echo', {}, here);
    expect((await afterRestart()).state, McpConnectionState.needsLogin);
  });
}
