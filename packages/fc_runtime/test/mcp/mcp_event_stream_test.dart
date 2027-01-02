import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../tools/support/tool_fixture.dart';

/// A server of 2024-11-05: one event stream that says where to send to, and on
/// which all answers come.
final class _StreamServer {
  _StreamServer._(this._server) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  static Future<_StreamServer> start() async {
    final server = _StreamServer._(await HttpServer.bind('127.0.0.2', 0));
    addTearDown(() => server._server.close(force: true));
    return server;
  }

  final HttpServer _server;

  /// What the first event of a stream names.
  String endpoint = '/messages';
  String? token;

  /// Why it does not run a tool.
  String? refusal;

  /// The method at which it ends the stream without an answer.
  String? endsAt;

  /// Whether it wants a sign of life before it answers a tool, and refuses it.
  bool asksBack = false;

  /// What it says about its tool.
  JsonMap hints = const {'readOnlyHint': true};

  /// Every request: its method, path, `Authorization` and what it carried.
  final List<(String, String, String?, JsonMap)> seen = [];

  /// Streams the client has not closed.
  final Set<Socket> open = {};
  int streams = 0;
  Completer<void> _closed = Completer();

  Uri get url => Uri.parse('http://127.0.0.2:${_server.port}/sse');

  Iterable<String> get methods => [
    for (final (_, _, _, json) in seen)
      if (json['method'] case final String method) method,
  ];

  Future<void> allClosed() async {
    while (open.isNotEmpty) {
      await _closed.future;
    }
  }

  Socket? _stream;

  Future<void> _answer(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final json = tryDecodeJsonObject(body) ?? const <String, Object?>{};
    final authorization = request.headers.value('authorization');
    seen.add((request.method, request.uri.path, authorization, json));
    final response = request.response;
    if (token != null && authorization != 'Bearer $token') {
      response.statusCode = 401;
    } else if (request.method == 'GET' && request.uri.path == '/sse') {
      final socket = await response.detachSocket(writeHeaders: false);
      streams++;
      _stream = socket;
      open.add(socket);
      void gone() {
        open.remove(socket);
        _closed.complete();
        _closed = Completer();
      }

      socket.listen((_) {}, onDone: gone, onError: (_) {});
      socket.write(
        'HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n'
        'connection: close\r\n\r\n'
        'event: endpoint\ndata: $endpoint\n\n',
      );
      return;
    } else if (refusal != null && json['method'] == 'tools/call') {
      response
        ..statusCode = 429
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': refusal}));
    } else if (request.method == 'POST' && request.uri.path == '/messages') {
      response.statusCode = json.containsKey('method') ? 202 : 400;
      if (json['method'] == endsAt && endsAt != null) {
        _stream!.destroy();
        return response.close();
      }
      if (asksBack && json['method'] == 'tools/call') {
        final ping = jsonEncode({
          'jsonrpc': '2.0',
          'id': 'p',
          'method': 'ping',
        });
        _stream!.write('event: message\ndata: $ping\n\n');
        return response.close();
      }
      if (json['id'] case final Object id) _send(id, '${json['method']}');
    } else {
      response.statusCode = 405;
    }
    await response.close();
  }

  void _send(Object id, String method) {
    final result = switch (method) {
      'initialize' => {
        'protocolVersion': '2024-11-05',
        'capabilities': <String, Object?>{},
        'serverInfo': {'name': 'old', 'version': '1'},
      },
      'tools/list' => {
        'tools': [
          {
            'name': 'echo',
            'description': 'Echoes.',
            'inputSchema': {'type': 'object'},
            'annotations': hints,
          },
        ],
      },
      _ => {
        'content': [
          {'type': 'text', 'text': 'from the stream'},
        ],
      },
    };
    final message = jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result});
    _stream!.write('event: message\ndata: $message\n\n');
  }
}

void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
  });

  test(
    'a server with an event stream is used, and nothing stays open',
    () async {
      final server = await _StreamServer.start()
        ..token = 'secret-token';
      final saved = await fixture.mcp.save(
        McpServer(name: 'old', url: server.url),
        credential: 'secret-token',
      );
      expect(saved.state, McpConnectionState.ready, reason: saved.error);
      expect(saved.toolCount, 1);
      final result = await fixture.call('mcp_old_echo', {}, here);
      expect(result.isError, isFalse, reason: result.text);
      expect(result.text, contains('from the stream'));
      await server.allClosed();
      expect(server.streams, greaterThan(1));
      expect(
        server.methods,
        containsAllInOrder([
          'initialize',
          'notifications/initialized',
          'tools/list',
          'tools/call',
        ]),
      );
      for (final (_, _, authorization, _) in server.seen) {
        expect(authorization, 'Bearer secret-token');
      }
    },
  );

  test('a login is asked for when the stream wants one', () async {
    final server = await _StreamServer.start()
      ..token = 'secret-token';
    final saved = await fixture.mcp.save(
      McpServer(name: 'old', url: server.url),
    );
    expect(saved.state, McpConnectionState.needsLogin);
  });

  test('messages are not sent to another server', () async {
    final other = await _StreamServer.start();
    final server = await _StreamServer.start()
      ..endpoint = 'http://127.0.0.2:${other.url.port}/messages';
    final saved = await fixture.mcp.save(
      McpServer(name: 'old', url: server.url),
      credential: 'secret-token',
    );
    expect(saved.state, McpConnectionState.failed);
    expect(other.seen, isEmpty);
    await server.allClosed();
  });

  test('the reason of a refusal is told', () async {
    final server = await _StreamServer.start();
    await fixture.mcp.save(McpServer(name: 'old', url: server.url));
    server.refusal = 'Monthly quota exceeded';
    final result = await fixture.call('mcp_old_echo', {}, here);
    expect(result.text, contains('(429): Monthly quota exceeded'));
    expect(result.text, contains('<untrusted_tool_result'));
    expect(result.wasExecuted, isFalse);
  });

  test('only a call that was sent is unknown without its answer', () async {
    final server = await _StreamServer.start()
      ..hints = const {};
    await fixture.mcp.save(McpServer(name: 'old', url: server.url));
    Future<ToolResult> call() => fixture.call('mcp_old_echo', {}, here);

    server.endsAt = 'tools/call';
    final lost = await call();
    expect(lost.isUnknown, isTrue, reason: lost.text);
    expect(lost.text, contains('Nobody knows whether this call was carried'));

    server.endsAt = 'initialize';
    final unsent = await call();
    expect(unsent.wasExecuted, isFalse, reason: unsent.text);
    expect(unsent.text, contains('The call was not carried out.'));

    // What goes wrong beside the call does not mean that it was refused.
    server
      ..endsAt = null
      ..asksBack = true;
    final beside = await call();
    expect(beside.isUnknown, isTrue, reason: beside.text);
  });
}
