import 'dart:convert';

import '../tools/support/tool_fixture.dart';
import 'fake_mcp_server.dart';

const _key = 'secret-key-0001';

void main() {
  late ToolFixture fixture;
  setUp(() => fixture = ToolFixture.create());

  /// A server that knows the user by what is in its address.
  Future<(FakeMcpServer, List<Uri>)> start() async {
    final server = await FakeMcpServer.start(
      '2026-07-28',
      address: '127.0.0.2',
    );
    final asked = <Uri>[];
    server.intercept = (request, _) async {
      asked.add(request.uri);
      final isKnown =
          request.uri.path.contains(_key) || request.uri.query.contains(_key);
      if (isKnown) return false;
      request.response.statusCode = 401;
      await request.response.close();
      return true;
    };
    return (server, asked);
  }

  Uri at(FakeMcpServer server, String rest) =>
      Uri.parse('http://127.0.0.2:${server.port}$rest');

  String configured() => jsonEncode(fixture.kernel.config.value(''));

  test('a key in the address is kept in the keychain', () async {
    final (server, asked) = await start();
    final whole = at(server, '/mcp?profile=home&exaApiKey=$_key');
    final saved = await fixture.mcp.save(McpServer(name: 'web', url: whole));
    expect(saved.state, McpConnectionState.ready, reason: saved.error);
    expect(saved.url, at(server, '/mcp?profile=home&exaApiKey=***'));
    expect(asked.map((uri) => uri.query).toSet(), {whole.query});
    expect(configured(), isNot(contains(_key)));
    expect(fixture.host.secrets.values.values.single, '$whole');

    // The page sends back what it was shown.
    asked.clear();
    final renamed = await fixture.mcp.save(
      saved.copyWith(title: () => 'Search'),
    );
    expect(renamed.state, McpConnectionState.ready, reason: renamed.error);
    expect(asked, isNotEmpty);

    // Somebody changes another part of it.
    asked.clear();
    final other = await fixture.mcp.save(
      McpServer(
        name: 'web',
        url: at(server, '/mcp?profile=work&exaApiKey=***'),
      ),
    );
    expect(other.state, McpConnectionState.ready, reason: other.error);
    expect(asked.map((uri) => uri.query).toSet(), {
      'profile=work&exaApiKey=$_key',
    });

    await fixture.mcp.remove('web');
    expect(fixture.host.secrets.values, isEmpty);
  });

  test('it goes to nobody else', () async {
    final (server, _) = await start();
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/mcp?token=$_key')),
    );
    // Somebody edits the address in the configuration.
    final (stranger, asked) = await start();
    await fixture.configure({
      'mcp_servers': {
        'web': {'url': '${at(stranger, '/mcp?token=***')}'},
      },
    });
    final edited = await fixture.mcp.reconnect('web');
    expect(edited.state, McpConnectionState.needsLogin);
    // The user moves the service to another place.
    final moved = await fixture.mcp.save(
      McpServer(name: 'web', url: at(stranger, '/other?token=***')),
    );
    expect(moved.state, McpConnectionState.needsLogin);
    expect(asked, isNotEmpty);
    expect('$asked', isNot(contains(_key)));
    expect(fixture.host.secrets.values, isEmpty);
  });

  test('it is in no message when the server is down', () async {
    final (server, _) = await start();
    final whole = at(server, '/mcp/sk-$_key-0002/sse');
    final saved = await fixture.mcp.save(McpServer(name: 'web', url: whole));
    expect(saved.url, at(server, '/mcp/***/sse'));
    expect(saved.state, McpConnectionState.ready, reason: saved.error);
    server.intercept = (request, _) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.destroy();
      return true;
    };
    final down = await fixture.mcp.reconnect('web');
    expect(down.state, McpConnectionState.failed);
    expect(down.error, contains('/mcp/***/sse'));
    expect(down.error, isNot(contains(_key)));
  });
}
