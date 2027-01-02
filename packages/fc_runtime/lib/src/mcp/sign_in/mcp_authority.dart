import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/service_sign_in.dart';
import '../../tools/net/host_kind.dart';
import '../../tools/net/safe_http.dart';
import '../mcp_protocol.dart';
import '../mcp_settings.dart' show originOfServer;
import 'mcp_challenge.dart';

/// Whether a sign-in at [server] is safe from others on the way: it is encrypted,
/// or stays at home.
bool canSignInAt(Uri server) => server.isScheme('https') || isAtHome(server);

/// Who signs people in for a server, and how.
final class McpAuthority {
  const McpAuthority({
    required this.server,
    required this.issuer,
    required this.authorize,
    required this.token,
    required this.resource,
    this.register,
    this.device,
    this.revoke,
    this.scope,
    this.authMethods = const [],
    this.grantTypes = const [],
    this.namesIssuer = false,
  });

  /// The MCP server itself.
  final Uri server;
  final String issuer;
  final Uri authorize;
  final Uri token;

  /// Where a program introduces itself. Null when only programs that the service
  /// knows already can sign people in.
  final Uri? register;

  /// Where a code is asked for that the user types in (RFC 8628).
  final Uri? device;
  final Uri? revoke;

  /// What the tokens are for (RFC 8707). Null for a server that does not
  /// describe itself: it is from before tokens were for one server.
  final String? resource;

  /// The access to ask for.
  final String? scope;

  /// How programs can prove who they are at [token]. Empty when it is not said.
  final List<String> authMethods;

  /// Empty when it is not said.
  final List<String> grantTypes;

  /// Whether the browser comes back with the issuer (RFC 9207).
  final bool namesIssuer;

  /// What services call themselves in the browser, where that is known to differ
  /// from their issuer. Each one is listed by itself, because the comparison is
  /// what keeps the answers of two services apart.
  static const Map<String, String> _otherNames = {
    'https://auth.monday.com/mcp': 'https://auth.monday.com',
  };

  /// Whether [name] is this issuer, as the browser names it. It is null when the
  /// browser names none.
  bool isCalled(String? name) => name == null
      ? !namesIssuer
      : _withoutEnd(name) == _withoutEnd(issuer) || name == _otherNames[issuer];
}

/// What was found at some addresses. [hadOutage] is true when there is nothing,
/// but one of them has a problem of its own.
typedef _Found = ({JsonMap? json, bool hadOutage});

/// Finds the [McpAuthority] of a server, as the MCP specification says: the
/// server names it in its own description (RFC 9728), and it describes itself
/// (RFC 8414 or OpenID Connect).
final class McpDiscovery {
  const McpDiscovery(this._http);

  static const Duration _timeout = Duration(seconds: 20);
  static const int _maxBytes = 512 * 1024;

  final SafeHttp _http;

  /// Throws a refusal with a [SignInProblem].
  Future<McpAuthority> of(Uri server, CancelToken cancel) async {
    final challenge = await _challengeOf(server, cancel);
    final described = await _describedBy(server, challenge.metadata, cancel);
    final about = described.json;
    final resource = about?.text('resource');
    if (resource != null && !_covers(resource, server)) {
      throw SignInProblem.refused.refusal(
        'The server says that it is another one.',
      );
    }
    final named = about?.strings('authorization_servers').firstOrNull;
    final issuer = Uri.tryParse(named ?? originOfServer(server));
    if (issuer == null || !_isSafe(issuer, server)) {
      throw SignInProblem.refused.refusal(
        'The server names no address for the sign-in that can be used.',
      );
    }
    final found = await _metadataOf(issuer, server, cancel);
    final metadata = found.json;
    final authorize = _endpoint(metadata, 'authorization_endpoint', server);
    final token = _endpoint(metadata, 'token_endpoint', server);
    if (metadata == null || authorize == null || token == null) {
      if (described.hadOutage || found.hadOutage) {
        throw SignInProblem.unreachable.refusal(
          'The sign-in of the service has a problem at the moment.',
        );
      }
      throw SignInProblem.notOffered.refusal(
        'The server offers no sign-in to apps.',
      );
    }
    final challenges = metadata.strings('code_challenge_methods_supported');
    if (challenges.isNotEmpty && !challenges.contains('S256')) {
      throw SignInProblem.refused.refusal(
        'The sign-in of the server is not safe enough for an app.',
      );
    }
    final wanted = switch (about?.strings('scopes_supported')) {
      final offered? when offered.isNotEmpty => offered.join(' '),
      _ => null,
    };
    final grantTypes = metadata.strings('grant_types_supported');
    final scope = challenge.scope ?? wanted;
    // Without it some services let nobody stay signed in.
    final staysSignedIn =
        scope != null &&
        metadata.strings('scopes_supported').contains('offline_access') &&
        (grantTypes.isEmpty || grantTypes.contains('refresh_token'));
    return McpAuthority(
      server: server,
      issuer: metadata.text('issuer')!,
      authorize: authorize,
      token: token,
      register: _endpoint(metadata, 'registration_endpoint', server),
      device: _endpoint(metadata, 'device_authorization_endpoint', server),
      revoke: _endpoint(metadata, 'revocation_endpoint', server),
      resource: resource,
      scope: staysSignedIn ? joinedScopes(scope, 'offline_access') : scope,
      authMethods: metadata.strings('token_endpoint_auth_methods_supported'),
      grantTypes: grantTypes,
      namesIssuer: metadata.flag(
        'authorization_response_iss_parameter_supported',
      ),
    );
  }

  /// Knocks without a login, because only the answer says where to get one.
  Future<McpChallenge> _challengeOf(Uri server, CancelToken cancel) async {
    final response = await _sent(
      () => _http.send(
        'POST',
        server,
        cancel: cancel,
        headers: const {
          'Accept': 'application/json, text/event-stream',
          'Content-Type': 'application/json',
        },
        body: utf8.encode(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': {
              'protocolVersion': handshakeVersions.first,
              'capabilities': const <String, Object?>{},
              'clientInfo': const {'name': 'FlutterClaw', 'version': '2'},
            },
          }),
        ),
        reach: ConfiguredReach(server),
        followRedirects: false,
        timeout: _timeout,
      ),
    );
    final header = response.header('www-authenticate');
    response.discard();
    return McpChallenge.parse(header);
  }

  Future<_Found> _describedBy(
    Uri server,
    Uri? named,
    CancelToken cancel,
  ) async {
    final path = _withoutEnd(server.path);
    final origin = originOfServer(server);
    const known = '/.well-known/oauth-protected-resource';
    var hadOutage = false;
    for (final url in {
      if (named != null && _isSafe(named, server)) '$named',
      '$origin$known$path',
      '$origin$known',
    }) {
      final found = await _read(Uri.parse(url), server, cancel);
      if (found.json case final json?) return (json: json, hadOutage: false);
      hadOutage |= found.isOut;
    }
    return (json: null, hadOutage: hadOutage);
  }

  Future<_Found> _metadataOf(Uri issuer, Uri server, CancelToken cancel) async {
    final origin = originOfServer(issuer);
    final path = _withoutEnd(issuer.path);
    final derived = '$origin/.well-known/oauth-authorization-server$path';
    var hadOutage = false;
    for (final url in {
      derived,
      '$origin/.well-known/openid-configuration$path',
      '$origin$path/.well-known/openid-configuration',
    }) {
      final found = await _read(Uri.parse(url), server, cancel);
      hadOutage |= found.isOut;
      final claimed = found.json?.text('issuer');
      if (claimed == null) continue;
      final itself = (json: found.json, hadOutage: false);
      if (_withoutEnd(claimed) == _withoutEnd('$issuer')) return itself;
      // Some services with several sign-ins put only their origin there. The
      // place of the document belongs to that origin, so nobody else wrote it.
      if (path.isNotEmpty &&
          _originOf(claimed) == origin &&
          _withoutEnd(Uri.parse(claimed).path).isEmpty &&
          url == derived &&
          '${found.from}' == '${Uri.parse(derived)}') {
        return itself;
      }
      // Otherwise it would send people to the sign-in of somebody else.
      throw SignInProblem.refused.refusal(
        'The sign-in of the server belongs to somebody else.',
      );
    }
    return (json: null, hadOutage: hadOutage);
  }

  /// The document is null when there is none. Services say that with any status,
  /// so only what is clearly a problem of their own counts as an outage.
  Future<({JsonMap? json, Uri from, bool isOut})> _read(
    Uri url,
    Uri server,
    CancelToken cancel,
  ) async {
    final response = await _sent(
      () => _http.send(
        'GET',
        url,
        cancel: cancel,
        headers: const {'Accept': 'application/json'},
        reach: ConfiguredReach(server),
        keepsToSite: true,
        timeout: _timeout,
      ),
    );
    if (!response.isOk) {
      response.discard();
      final status = response.status;
      return (
        json: null,
        from: response.url,
        isOut: status == 429 || status >= 500,
      );
    }
    final (:bytes, :wasCut) = await _sent(
      () => response.read(maxBytes: _maxBytes, timeout: _timeout),
    );
    final json = tryDecodeJsonObject(utf8.decode(bytes, allowMalformed: true));
    return (json: wasCut ? null : json, from: response.url, isOut: false);
  }

  static Future<T> _sent<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on SafeHttpException catch (error) {
      throw SignInProblem.unreachable.refusal(error.message);
    }
  }

  static Uri? _endpoint(JsonMap? metadata, String name, Uri server) {
    final url = Uri.tryParse(metadata?.text(name) ?? '');
    return url != null && _isSafe(url, server) ? url : null;
  }

  /// Codes and tokens go over HTTPS, or to the very server that the user has
  /// chosen without it, at home.
  static bool _isSafe(Uri url, Uri server) =>
      url.host.isNotEmpty &&
      url.userInfo.isEmpty &&
      (url.isScheme('https') ||
          url.isScheme('http') &&
              canSignInAt(server) &&
              originOfServer(url) == originOfServer(server));

  /// Whether tokens for [resource] are for [server].
  static bool _covers(String resource, Uri server) {
    final url = Uri.tryParse(resource);
    if (url == null || _originOf(resource) != originOfServer(server)) {
      return false;
    }
    final path = _withoutEnd(url.path);
    return path.isEmpty ||
        _withoutEnd(server.path) == path ||
        server.path.startsWith('$path/');
  }

  static String? _originOf(String text) => switch (Uri.tryParse(text)) {
    final url? when url.host.isNotEmpty => originOfServer(url),
    _ => null,
  };
}

String _withoutEnd(String text) =>
    text.endsWith('/') ? text.substring(0, text.length - 1) : text;
