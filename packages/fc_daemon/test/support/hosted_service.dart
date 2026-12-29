import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// An MCP server on this computer that knows the user by the key in its address,
/// as hosted services do.
final class HostedService {
  HostedService._(this._server) {
    _server.listen(_answer);
  }

  static Future<HostedService> start() async {
    final server = await HttpServer.bind('127.0.0.2', 0);
    addTearDown(() => server.close(force: true));
    return HostedService._(server);
  }

  static const String key = 'address-key-0014';

  final HttpServer _server;

  /// What was asked for since the last look at it.
  final Set<String> _asked = {};

  Set<String> takeAsked() {
    final asked = {..._asked};
    _asked.clear();
    return asked;
  }

  /// The whole address with [rest] at its end.
  String at(String rest) => 'http://127.0.0.2:${_server.port}$rest';

  Future<void> _answer(HttpRequest request) async {
    final json = tryDecodeJsonObject(await utf8.decoder.bind(request).join());
    _asked.add('${request.uri}');
    final isKnown = request.uri.queryParameters['api_key'] == key;
    final result = switch (json?['method']) {
      'server/discover' => {
        'supportedVersions': ['2026-07-28'],
      },
      'tools/list' => {
        'tools': [
          {
            'name': 'find',
            'inputSchema': {'type': 'object'},
          },
        ],
      },
      _ => null,
    };
    request.response
      ..statusCode = !isKnown
          ? 401
          : result == null
          ? 404
          : 200
      ..headers.set('content-type', 'application/json');
    if (isKnown && result != null) {
      request.response.write(
        jsonEncode({'jsonrpc': '2.0', 'id': json!['id'], 'result': result}),
      );
    }
    await request.response.close();
  }
}
