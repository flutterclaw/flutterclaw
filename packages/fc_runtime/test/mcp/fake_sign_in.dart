import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'fake_mcp_server.dart';

/// The sign-in of a [FakeMcpServer], at the same address. It refuses what breaks
/// the rules of OAuth 2.1.
final class FakeSignIn {
  FakeSignIn(this.server) {
    server
      // Without encryption, people sign in at home only.
      ..host = 'mcp.local'
      ..token = 'nobody has this'
      ..intercept = _answer;
  }

  final FakeMcpServer server;

  /// Changes of what it says about itself. Null takes something out.
  JsonMap metadata = {};
  JsonMap resource = {};

  /// Changes of the answers to a registration and to a request for a token.
  JsonMap registration = {};
  JsonMap tokens = {'expires_in': 3600};
  String challenge = '';
  bool describesResource = true;
  bool refusesExtras = false;

  /// What it answers at some paths instead, without a document.
  Map<String, int> failures = {};

  /// Answers the next request for a token with this, when it is set.
  ({int status, JsonMap json})? tokenFailure;

  /// What it says about the codes people type in, in turn. The last one stays.
  List<JsonMap> codeAnswers = [
    {'error': 'authorization_pending'},
  ];
  JsonMap code = {
    'device_code': 'device-1',
    'user_code': 'WDJB-MJHT',
    'verification_uri': 'https://service.test/device',
    'expires_in': 900,
    'interval': 5,
  };
  final List<Map<String, String>> codeRequests = [];

  final List<JsonMap> registered = [];
  final List<Map<String, String>> tokenRequests = [];
  final List<String?> tokenLogins = [];
  final Completer<Map<String, String>> _givenBack = Completer();
  final List<String> asked = [];

  /// Runs while a token is being asked for.
  Future<void> Function()? beforeToken;

  Map<String, String>? _page;
  String? refresh;
  int _count = 0;

  /// What the phone says when it gives a token back.
  Future<Map<String, String>> get givenBack => _givenBack.future;

  String get origin => 'http://${server.host}:${server.port}';

  JsonMap _with(JsonMap plain, JsonMap changes) =>
      {...plain, ...changes}..removeWhere((_, value) => value == null);

  /// Ends the token that is in use now.
  void expireToken() => server.token = 'nobody has this';

  Future<bool> _answer(HttpRequest request, JsonMap json) async {
    final path = request.uri.path;
    asked.add(path);
    Future<bool> write(JsonMap body, [int status = 200]) async {
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
      return true;
    }

    if (failures[path] case final status?) return write({}, status);
    if (path == '/mcp') {
      if (request.headers.value('authorization') == 'Bearer ${server.token}') {
        return false;
      }
      request.response
        ..statusCode = 401
        ..headers.set(
          'www-authenticate',
          'Bearer error="invalid_token"$challenge',
        );
      await request.response.close();
      return true;
    }
    if (path == '/.well-known/oauth-protected-resource/mcp' &&
        describesResource) {
      return write(
        _with({
          'resource': '$origin/mcp',
          'authorization_servers': [origin],
        }, resource),
      );
    }
    if (path == '/.well-known/oauth-authorization-server') {
      return write(
        _with({
          'issuer': origin,
          'authorization_endpoint': '$origin/authorize?brand=1',
          'token_endpoint': '$origin/token',
          'registration_endpoint': '$origin/register',
          'revocation_endpoint': '$origin/revoke',
          'code_challenge_methods_supported': ['S256'],
          'token_endpoint_auth_methods_supported': ['none'],
        }, metadata),
      );
    }
    if (path == '/register') {
      registered.add(json);
      if (refusesExtras && json.containsKey('application_type')) {
        return write({'error': 'invalid_client_metadata'}, 400);
      }
      return write(_with({...json, 'client_id': 'app-1'}, registration), 201);
    }
    final seen = server.seen.last;
    final form = Uri.splitQueryString(seen.body);
    if (path == '/revoke') {
      if (!_givenBack.isCompleted) _givenBack.complete(form);
      return write({});
    }
    if (path == '/device') {
      codeRequests.add(form);
      return write(code);
    }
    if (path != '/token') {
      request.response.statusCode = 404;
      await request.response.close();
      return true;
    }
    tokenRequests.add(form);
    tokenLogins.add(request.headers.value('authorization'));
    await beforeToken?.call();
    if (tokenFailure case (:final status, :final json)) {
      tokenFailure = null;
      return write(json, status);
    }
    if (form['grant_type'] == 'urn:ietf:params:oauth:grant-type:device_code') {
      final answer = codeAnswers.length > 1
          ? codeAnswers.removeAt(0)
          : codeAnswers.single;
      if (answer.isNotEmpty) return write(answer);
      _count++;
      server.token = 'token-$_count';
      refresh = 'refresh-$_count';
      return write(
        _with({
          'access_token': server.token,
          'token_type': 'bearer',
          'refresh_token': refresh,
        }, tokens),
      );
    }
    final page = _page;
    final isRight = switch (form['grant_type']) {
      'authorization_code' =>
        page != null &&
            form['code'] == 'code-$_count' &&
            form['redirect_uri'] == page['redirect_uri'] &&
            base64Url
                    .encode(
                      sha256
                          .convert(ascii.encode(form['code_verifier']!))
                          .bytes,
                    )
                    .replaceAll('=', '') ==
                page['code_challenge'],
      'refresh_token' => refresh != null && form['refresh_token'] == refresh,
      _ => false,
    };
    // Both are good for one time.
    _page = null;
    if (!isRight) return write({'error': 'invalid_grant'}, 400);
    _count++;
    server.token = 'token-$_count';
    refresh = 'refresh-$_count';
    return write(
      _with({
        'access_token': server.token,
        'token_type': 'Bearer',
        'refresh_token': refresh,
      }, tokens),
    );
  }

  /// Does what the user and their browser do on [page]. Returns what the page
  /// of this phone answers.
  Future<int> agree(
    Uri page, {
    Map<String, String>? answer,
    String app = 'app-1',
  }) async {
    final asked = page.queryParameters;
    expect('${page.origin}${page.path}', '$origin/authorize');
    expect(asked['brand'], '1');
    expect(asked['response_type'], 'code');
    expect(asked['code_challenge_method'], 'S256');
    expect(asked['client_id'], app);
    final redirect = asked['redirect_uri']!;
    if (registered.isNotEmpty) {
      expect(registered.last.strings('redirect_uris'), [redirect]);
    }
    _page = asked;
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse(redirect).replace(
          queryParameters: {
            'state': asked['state'],
            ...answer ?? {'code': 'code-$_count'},
          },
        ),
      );
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }
}
