import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// One request as the server saw it.
typedef SeenRequest = ({
  String method,
  Uri uri,
  Map<String, String> headers,
  Uint8List body,
});

typedef Route = FutureOr<void> Function(HttpRequest request, SeenRequest seen);

/// The web side of a Hermes server on a free port of this machine: status,
/// sign-in with rotating tokens, socket tickets, and any other [routes].
final class FakeSite {
  FakeSite._(this._server) {
    _server.listen((request) => unawaited(_serve(request)));
  }

  static Future<FakeSite> start() async =>
      FakeSite._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final List<SeenRequest> seen = [];

  /// By `METHOD /path`.
  final Map<String, Route> routes = {};
  final List<WebSocket> sockets = [];
  bool requiresSignIn = true;

  /// What a socket request gets instead of a socket.
  int? socketStatus;

  /// How many socket requests are refused before one is taken.
  int socketRefusals = 0;
  bool confirmsProtocol = true;
  String gatewayState = 'running';
  int _issued = 0;
  String? accessToken;
  String? refreshToken;
  String? _challenge;
  final Set<String> _tickets = {};

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  GatewayAddress get address => GatewayAddress.parse('$base');

  Iterable<String> get paths =>
      seen.map((request) => '${request.method} ${request.uri.path}');

  Future<void> close() => _server.close(force: true);

  /// Tokens like after a sign-in.
  JsonMap issueTokens() {
    _issued++;
    accessToken = 'access-$_issued';
    refreshToken = 'refresh-$_issued';
    return {
      'access_token': accessToken,
      'refresh_token': refreshToken,
      'token_type': 'Bearer',
      'expires_at':
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
          1000,
      'provider': 'basic',
      'user_id': 'u1',
    };
  }

  /// What a browser does on the sign-in page: come back with a code.
  Future<HttpClientResponse> browse(
    Uri page, {
    Map<String, String>? answer,
  }) async {
    final query = page.queryParameters;
    _challenge = query['code_challenge'];
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse(query['redirect_uri']!).replace(
          queryParameters:
              answer ?? {'code': 'code-1', 'state': query['state']},
        ),
      );
      final response = await request.close();
      await response.drain<void>();
      return response;
    } finally {
      client.close();
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    final body = BytesBuilder();
    // Behind the head of a socket request there is no body that ends.
    if (request.uri.path != '/api/ws') await request.forEach(body.add);
    final record = (
      method: request.method,
      uri: request.uri,
      headers: headers,
      body: body.takeBytes(),
    );
    seen.add(record);
    final route = routes['${request.method} ${request.uri.path}'];
    if (route != null) {
      await route(request, record);
    } else {
      await _answer(request, record);
    }
  }

  static Future<void> reply(
    HttpRequest request,
    Object? json, {
    int status = 200,
    Map<String, String> headers = const {},
  }) async {
    final response = request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json;
    headers.forEach(response.headers.set);
    response.write(jsonEncode(json));
    await response.close();
  }

  Future<void> _answer(HttpRequest request, SeenRequest seen) async {
    JsonMap json() => tryDecodeJsonObject(utf8.decode(seen.body))!;
    final isSignedIn =
        seen.headers['authorization'] == 'Bearer $accessToken' ||
        seen.headers['x-hermes-session-token'] == 'key';
    switch (request.uri.path) {
      case '/api/status':
        await reply(request, {
          'version': '1.0.6',
          'auth_required': requiresSignIn,
          'auth_flows': ['cookie', 'native_pkce'],
          'auth_providers': ['basic'],
          'gateway_state': gatewayState,
        });
      case '/api/auth/providers':
        await reply(request, {
          'providers': [
            {'name': 'basic', 'display_name': 'Password'},
          ],
        });
      case '/auth/native/token':
        final verifier = json().requireStr('code_verifier');
        final isRight =
            json()['code'] == 'code-1' &&
            base64UrlNoPad(sha256.convert(ascii.encode(verifier)).bytes) ==
                _challenge;
        await (isRight
            ? reply(
                request,
                issueTokens(),
                headers: const {'x-hermes-login-id': 'login-1'},
              )
            : reply(request, {'detail': 'invalid'}, status: 400));
      case '/auth/native/refresh':
        await (json()['refresh_token'] == refreshToken
            ? reply(request, issueTokens())
            : reply(request, {'detail': 'invalid_grant'}, status: 401));
      case '/auth/native/logout':
        accessToken = refreshToken = null;
        await reply(request, {'ok': true});
      case '/api/auth/me' when isSignedIn:
        await reply(request, {'user_id': 'u1'});
      case '/api/auth/ws-ticket' when isSignedIn:
        final ticket = 'ticket-${_tickets.length + 1}';
        _tickets.add(ticket);
        await reply(request, {'ticket': ticket, 'ttl_seconds': 30});
      case '/api/ws':
        await _upgrade(request, seen);
      default:
        await (isSignedIn
            ? reply(request, {'detail': 'No such API endpoint: x'}, status: 404)
            : reply(request, {'detail': 'Unauthorized'}, status: 401));
    }
  }

  Future<void> _upgrade(HttpRequest request, SeenRequest seen) async {
    final offered = (seen.headers['sec-websocket-protocol'] ?? '')
        .split(',')
        .map((name) => name.trim())
        .toList();
    final ticket = offered
        .where((name) => name.startsWith('hermes-gateway-ticket.'))
        .map((name) => name.split('.').last)
        .firstOrNull;
    final isAllowed =
        _tickets.remove(ticket) ||
        (!requiresSignIn && request.uri.queryParameters['token'] == 'key');
    if (socketStatus != null || socketRefusals-- > 0 || !isAllowed) {
      request.response.statusCode = socketStatus ?? 403;
      await request.response.close();
      return;
    }
    sockets.add(
      await WebSocketTransformer.upgrade(
        request,
        protocolSelector: ticket == null || !confirmsProtocol
            ? null
            : (_) => 'hermes-gateway-v1',
      ),
    );
  }
}
