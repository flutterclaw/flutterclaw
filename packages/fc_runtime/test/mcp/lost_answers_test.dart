import 'dart:convert';

import '../tools/support/tool_fixture.dart';
import 'fake_mcp_server.dart';

const String _unknown = 'Nobody knows whether this call was carried out';
const String _notDone = 'The call was not carried out.';

/// What the model learns of a call whose answer did not come.
void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
  });

  /// A server with a tool that changes something, and one that only reads.
  Future<FakeMcpServer> shop([String version = '2025-11-25']) async {
    final server = await FakeMcpServer.start(version);
    server.tools = [
      FakeMcpServer.tool('create_invoice', annotations: const {}),
      FakeMcpServer.tool('list_invoices'),
    ];
    await fixture.mcp.save(McpServer(name: 'shop', url: server.url));
    return server;
  }

  Future<ToolResult> create() =>
      fixture.call('mcp_shop_create_invoice', {'amount': 120}, here);

  void drop(FakeMcpServer server) => server.intercept = (request, json) async {
    if (json['method'] != 'tools/call') return false;
    final socket = await request.response.detachSocket(writeHeaders: false);
    socket.destroy();
    return true;
  };

  void refuse(
    FakeMcpServer server,
    Set<String> methods,
    int status, [
    String body = '',
  ]) => server.intercept = (request, json) async {
    if (!methods.contains(json['method'])) return false;
    request.response
      ..statusCode = status
      ..headers.set('content-type', 'application/json')
      ..add(utf8.encode(body));
    await request.response.close();
    return true;
  };

  for (final version in ['2026-07-28', '2025-11-25']) {
    test('a lost answer is told as unknown, in our words, $version', () async {
      final server = await shop(version);
      drop(server);
      final result = await create();
      expect(result.isError, isTrue);
      expect(result.wasExecuted, isTrue);
      expect(result.text, contains(_unknown));
      // Nobody else has worded any of it.
      expect(result.text, isNot(contains('<untrusted')));
      expect(server.of('tools/call'), hasLength(1));
      expect(result.isUnknown, isTrue);
    });
  }

  test('an error in front of the server leaves it unknown', () async {
    final server = await shop();
    refuse(server, {'tools/call'}, 504, '{"message":"Upstream is late"}');
    final result = await create();
    expect(result.isUnknown, isTrue);
    final [quoted, ours] = result.text.split('</untrusted_tool_result>');
    expect(quoted, contains('(504): Upstream is late'));
    expect(ours, contains(_unknown));
  });

  test('an answer is not unknown, also one that says no', () async {
    final server = await shop();
    refuse(server, {'tools/call'}, 422, '{"message":"No such customer"}');
    final refused = await create();
    expect(refused.wasExecuted, isFalse);
    expect(refused.text, contains('$_notDone The server answered'));
    expect(refused.text, isNot(contains(_unknown)));
    server
      ..intercept = null
      ..onCall = (_) => {
        'result': {
          'isError': true,
          'content': [
            {'type': 'text', 'text': 'The amount is missing'},
          ],
        },
      };
    final failed = await create();
    expect(failed.text, contains('The amount is missing'));
    expect(failed.text, isNot(contains(_unknown)));
    expect(failed.isUnknown, isFalse);
    expect(failed.wasExecuted, isTrue);
  });

  for (final (status, body) in [
    (503, ''),
    (
      200,
      '{"jsonrpc":"2.0","id":null,'
          '"error":{"code":-32603,"message":"Database is down"}}',
    ),
  ]) {
    test('a handshake that fails with $status "$body" sends nothing', () async {
      final server = await shop()
        ..session = 'another';
      refuse(server, {'initialize', 'server/discover'}, status, body);
      final result = await create();
      expect(result.isError, isTrue);
      expect(result.wasExecuted, isFalse, reason: result.text);
      expect(result.text, contains(_notDone));
      expect(result.text, isNot(contains(_unknown)));
    });
  }

  test('a tool that only reads may simply be called again', () async {
    final server = await shop();
    drop(server);
    final result = await fixture.call('mcp_shop_list_invoices', {}, here);
    expect(result.isError, isTrue);
    expect(result.isUnknown, isFalse);
    expect(result.text, isNot(contains(_unknown)));
  });
}
