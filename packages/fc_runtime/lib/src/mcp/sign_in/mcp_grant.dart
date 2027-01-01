import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// How this app introduced itself to a service.
@immutable
final class McpAppId {
  const McpAppId({required this.id, required this.method, this.secret});

  static const String none = 'none';
  static const String inBody = 'client_secret_post';
  static const String inHeader = 'client_secret_basic';

  final String id;

  /// Not a secret of anybody: each sign-in gets its own, and it is only worth
  /// something together with a code or a token.
  final String? secret;

  /// How it proves who it is: [none], [inBody] or [inHeader].
  final String method;
}

/// What a service gave FlutterClaw to act for the user. It is one entry of the
/// keychain.
@immutable
final class McpGrant {
  const McpGrant({
    required this.origin,
    required this.token,
    required this.app,
    required this.tokenEndpoint,
    this.revokeEndpoint,
    this.resource,
    this.refreshToken,
    this.expiresAt,
    this.scope,
  });

  /// Null for something else than a grant.
  static McpGrant? read(String? entry) {
    final json = tryDecodeJsonObject(entry ?? '');
    final origin = json?.text('origin');
    final token = json?.text('token');
    final client = json?.text('client');
    final endpoint = Uri.tryParse(json?.text('endpoint') ?? '');
    if (origin == null || token == null || client == null) return null;
    if (endpoint == null || endpoint.host.isEmpty) return null;
    final expires = json!.integer('expires');
    return McpGrant(
      origin: origin,
      token: token,
      app: McpAppId(
        id: client,
        secret: json.text('client_secret'),
        method: json.text('client_auth') ?? McpAppId.none,
      ),
      tokenEndpoint: endpoint,
      revokeEndpoint: Uri.tryParse(json.text('revoke') ?? ''),
      resource: json.text('resource'),
      refreshToken: json.text('refresh'),
      expiresAt: expires == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expires, isUtc: true),
      scope: json.text('scope'),
    );
  }

  /// Of the server it is for. Nobody else gets the token.
  final String origin;
  final String token;
  final McpAppId app;
  final Uri tokenEndpoint;
  final Uri? revokeEndpoint;
  final String? resource;
  final String? refreshToken;

  /// Null when the service did not say.
  final DateTime? expiresAt;
  final String? scope;

  JsonMap toJson() => {
    'origin': origin,
    'token': token,
    'client': app.id,
    'client_secret': ?app.secret,
    'client_auth': app.method,
    'endpoint': '$tokenEndpoint',
    'revoke': ?revokeEndpoint?.toString(),
    'resource': ?resource,
    'refresh': ?refreshToken,
    'expires': ?expiresAt?.millisecondsSinceEpoch,
    'scope': ?scope,
  };
}
