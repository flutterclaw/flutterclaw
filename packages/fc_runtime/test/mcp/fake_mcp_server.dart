import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../tools/support/tool_fixture.dart';

/// One JSON-RPC message a test server received.
final class SeenMessage {
  const SeenMessage(this.httpMethod, this.headers, this.json, this.body);

  final String httpMethod;
  final String body;
  final Map<String, String> headers;
  final JsonMap json;

  String get method => json.str('method') ?? '';
}

/// An MCP server on the loopback address that behaves as the version
/// [protocol] demands and refuses requests that break its rules.
final class FakeMcpServer {
  FakeMcpServer._(this._server, this.protocol, {required this.usesStream}) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  /// Turns the server off, connections included.
  Future<void> close() => _server.close(force: true);

  static Future<FakeMcpServer> start(
    String protocol, {
    bool usesStream = false,
    String address = '127.0.0.1',
  }) async {
    final server = FakeMcpServer._(
      await HttpServer.bind(address, 0),
      protocol,
      usesStream: usesStream,
    );
    addTearDown(() => server._server.close(force: true));
    return server;
  }

  final HttpServer _server;
  final String protocol;

  /// Whether answers come as an event stream instead of plain JSON.
  final bool usesStream;

  final List<SeenMessage> seen = [];
  List<JsonMap> tools = [tool('echo')];
  String? token;

  /// Messages to send ahead of the next answer in a stream.
  final List<JsonMap> asides = [];

  /// Result or error of `tools/call`.
  FutureOr<JsonMap> Function(JsonMap params) onCall = (params) => {
    'result': {
      'content': [
        {'type': 'text', 'text': jsonEncode(params['arguments'])},
      ],
    },
  };

  /// The files it offers, by address, as `resources/read` returns them. Null for
  /// a server without that.
  Map<String, JsonMap>? resources;

  JsonMap get _capabilities => {
    'tools': {'listChanged': true},
    if (resources != null) 'resources': const <String, Object?>{},
  };

  /// Takes over a request completely when it returns true.
  FutureOr<bool> Function(HttpRequest request, JsonMap json)? intercept;

  int pageSize = 100;
  int? ttlMs;
  int _sessions = 0;
  String? session;

  bool get isModern => protocol == '2026-07-28';

  Uri get url => Uri.parse('http://$host:${_server.port}/mcp');

  /// On the internet, as far as the phone can tell.
  String host = 'mcp.test';

  int get port => _server.port;

  List<SeenMessage> of(String method) =>
      seen.where((message) => message.method == method).toList();

  static JsonMap tool(
    String name, {
    JsonMap properties = const {},
    JsonMap annotations = const {'readOnlyHint': true},
    String? description,
  }) => {
    'name': name,
    'description': description ?? 'Does $name.',
    'inputSchema': {'type': 'object', 'properties': properties},
    'annotations': annotations,
  };

  Future<void> _answer(HttpRequest request) async {
    try {
      final body = await utf8.decoder.bind(request).join();
      final json = tryDecodeJsonObject(body) ?? const <String, Object?>{};
      final headers = <String, String>{};
      request.headers.forEach(
        (name, values) => headers[name] = values.join(', '),
      );
      final message = SeenMessage(request.method, headers, json, body);
      seen.add(message);
      if (await intercept?.call(request, json) ?? false) return;
      await _handle(request.response, message);
      await request.response.close();
    } on Exception {
      // The client went away, which some tests do on purpose.
    }
  }

  Future<void> _handle(HttpResponse response, SeenMessage message) async {
    final id = message.json['id'];
    if (token != null && message.headers['authorization'] != 'Bearer $token') {
      response
        ..statusCode = 401
        ..headers.set('www-authenticate', 'Bearer');
      return;
    }
    Future<void> fail(int status, int code, String text, [JsonMap? data]) =>
        _write(response, {
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': code, 'message': text, 'data': ?data},
        }, status: status);

    if (message.httpMethod == 'DELETE') {
      session = null;
      return;
    }
    final version = message.headers['mcp-protocol-version'];
    if (isModern) {
      if (message.method == 'initialize') {
        return fail(404, -32601, 'Method not found');
      }
      final meta = message.json.object('params')?.object('_meta');
      if (version != protocol ||
          meta?['io.modelcontextprotocol/protocolVersion'] != protocol) {
        return fail(400, -32022, 'Unsupported protocol version', {
          'supported': [protocol],
        });
      }
      if (message.headers['mcp-method'] != message.method ||
          _named.containsKey(message.method) &&
              _decoded(message.headers['mcp-name']) !=
                  message.json.object('params')?.str(_named[message.method]!)) {
        return fail(400, -32020, 'Header mismatch');
      }
    } else if (message.method == 'initialize') {
      session = 'session-${++_sessions}';
      response.headers.set('mcp-session-id', session!);
      return _write(response, {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'protocolVersion': protocol,
          'capabilities': _capabilities,
          'serverInfo': {'name': 'fake', 'version': '1'},
        },
      });
    } else {
      final sent = message.headers['mcp-session-id'];
      if (sent == null) return fail(400, -32600, 'No session');
      if (sent != session) return fail(404, -32001, 'Session not found');
      if (version != protocol) return fail(400, -32600, 'No version');
      if (id == null || !message.json.containsKey('method')) {
        response.statusCode = 202;
        return;
      }
    }
    final params = message.json.object('params') ?? const {};
    final answer = switch (message.method) {
      'server/discover' when isModern => {
        'result': {
          'supportedVersions': [protocol],
          'capabilities': _capabilities,
        },
      },
      'resources/list' when resources != null => {
        'result': {
          'resources': [
            for (final MapEntry(:key, :value) in resources!.entries)
              {'uri': key, 'name': 'File $key', 'mimeType': value['mimeType']},
          ],
        },
      },
      'resources/read' when resources?[params['uri']] != null => {
        'result': {
          'contents': [
            {'uri': params['uri'], ...resources![params['uri']]!},
          ],
        },
      },
      'resources/read' => {
        'error': {'code': -32602, 'message': 'Resource not found'},
      },
      'tools/list' => _page(int.parse(params.str('cursor') ?? '0')),
      'tools/call' => await onCall(params),
      _ => {
        'error': {'code': -32601, 'message': 'Method not found'},
      },
    };
    await _write(response, {'jsonrpc': '2.0', 'id': id, ...answer});
  }

  /// What `Mcp-Name` repeats.
  static const Map<String, String> _named = {
    'tools/call': 'name',
    'resources/read': 'uri',
  };

  static String? _decoded(String? value) =>
      value != null && value.startsWith('=?base64?')
      ? utf8.decode(base64.decode(value.substring(9, value.length - 2)))
      : value;

  JsonMap _page(int from) => {
    'result': {
      'tools': tools.skip(from).take(pageSize).toList(),
      if (from + pageSize < tools.length) 'nextCursor': '${from + pageSize}',
      'ttlMs': ?ttlMs,
    },
  };

  Future<void> _write(
    HttpResponse response,
    JsonMap answer, {
    int status = 200,
  }) async {
    response.statusCode = status;
    if (!usesStream || status != 200) {
      response.headers.set('content-type', 'application/json');
      response.add(utf8.encode(jsonEncode(answer)));
      return;
    }
    response.headers.set('content-type', 'text/event-stream');
    for (final aside in [...asides, answer]) {
      // Data of one event may be spread over several lines.
      final lines = const JsonEncoder.withIndent(' ').convert(aside);
      response.write('event: message\n');
      for (final line in lines.split('\n')) {
        response.add(utf8.encode('data: $line\n'));
      }
      response.write('\n');
    }
    asides.clear();
  }
}
