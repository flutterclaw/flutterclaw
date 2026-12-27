import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'system.dart';

/// The gateway's welcome: who it is, what it can do and what it granted.
@immutable
final class GatewayHello {
  const GatewayHello({
    required this.protocol,
    required this.server,
    required this.methods,
    required this.events,
    required this.capabilities,
    required this.auth,
    required this.policy,
    required this.presence,
    required this.sessionDefaults,
    this.uptime,
  });

  /// Throws [FormatException] if [json] is not a `hello-ok` payload.
  factory GatewayHello.fromJson(JsonMap json) {
    if (json['type'] != 'hello-ok') {
      throw const FormatException('Not a hello-ok payload');
    }
    final features = json.object('features') ?? const {};
    final snapshot = json.object('snapshot') ?? const {};
    final uptimeMs = snapshot.integer('uptimeMs');
    return GatewayHello(
      protocol: json.requireInt('protocol'),
      server: GatewayServer.fromJson(json.object('server') ?? const {}),
      methods: features.strings('methods').toSet(),
      events: features.strings('events').toSet(),
      capabilities: features.strings('capabilities').toSet(),
      auth: GrantedAuth.fromJson(json.object('auth') ?? const {}),
      policy: GatewayPolicy.fromJson(json.object('policy') ?? const {}),
      presence: [
        for (final p in snapshot.objects('presence')) PresenceEntry.fromJson(p),
      ],
      sessionDefaults: SessionDefaults.fromJson(
        snapshot.object('sessionDefaults') ?? const {},
      ),
      uptime: uptimeMs == null ? null : Duration(milliseconds: uptimeMs),
    );
  }

  final int protocol;
  final GatewayServer server;

  /// Methods this gateway offers. Empty on gateways that do not say.
  final Set<String> methods;
  final Set<String> events;

  /// Optional behaviors, such as `node-permission-errors`.
  final Set<String> capabilities;
  final GrantedAuth auth;
  final GatewayPolicy policy;
  final List<PresenceEntry> presence;
  final SessionDefaults sessionDefaults;
  final Duration? uptime;

  /// Whether [method] may be called; true if the gateway sent no list.
  bool offers(String method) => methods.isEmpty || methods.contains(method);
}

/// Identity of the gateway process.
@immutable
final class GatewayServer {
  const GatewayServer({this.version, this.connectionId, this.bootId});

  factory GatewayServer.fromJson(JsonMap json) => GatewayServer(
    version: json.text('version'),
    connectionId: json.text('connId'),
    bootId: json.text('bootId'),
  );

  final String? version;
  final String? connectionId;

  /// Changes when the gateway restarts.
  final String? bootId;
}

/// The rights of this connection.
@immutable
final class GrantedAuth {
  const GrantedAuth({
    this.role,
    this.method,
    this.scopes = const [],
    this.deviceToken,
    this.otherTokens = const [],
  });

  factory GrantedAuth.fromJson(JsonMap json) => GrantedAuth(
    role: json.text('role'),
    method: json.text('method'),
    scopes: json.strings('scopes'),
    deviceToken: IssuedToken.tryParse(json),
    otherTokens: [
      for (final t in json.objects('deviceTokens')) ?IssuedToken.tryParse(t),
    ],
  );

  final String? role;

  /// How the gateway recognised us: `token`, `device-token`,
  /// `bootstrap-token`, `password` and others.
  final String? method;
  final List<String> scopes;

  /// The token for the role of this connection.
  final IssuedToken? deviceToken;

  /// Tokens for further roles, handed out when a setup code pairs a phone as
  /// node and operator at once.
  final List<IssuedToken> otherTokens;

  /// Every token to keep, the one of this connection first.
  Iterable<IssuedToken> get issuedTokens => [?deviceToken, ...otherTokens];
}

/// A device token as the gateway hands it out. Secret.
@immutable
final class IssuedToken {
  const IssuedToken({
    required this.token,
    required this.role,
    this.scopes = const [],
    this.issuedAtMs,
  });

  static IssuedToken? tryParse(JsonMap json) {
    final token = json.text('deviceToken');
    final role = json.text('role');
    if (token == null || role == null) return null;
    return IssuedToken(
      token: token,
      role: role,
      scopes: json.strings('scopes'),
      issuedAtMs: json.integer('issuedAtMs'),
    );
  }

  final String token;
  final String role;
  final List<String> scopes;
  final int? issuedAtMs;
}

/// Limits the client has to respect.
@immutable
final class GatewayPolicy {
  const GatewayPolicy({
    this.maxPayload = 26214400,
    this.tickInterval = const Duration(seconds: 30),
    this.maxAttachmentBytes,
    this.maxImageBytes,
  });

  factory GatewayPolicy.fromJson(JsonMap json) {
    final attachments = json.object('attachments') ?? const {};
    final tickMs = json.integer('tickIntervalMs') ?? 0;
    final maxPayload = json.integer('maxPayload') ?? 0;
    return GatewayPolicy(
      maxPayload: maxPayload > 0 ? maxPayload : 26214400,
      // A lower bound keeps a misconfigured gateway from making the phone
      // reconnect all the time.
      tickInterval: Duration(
        milliseconds: tickMs <= 0
            ? 30000
            : tickMs < 1000
            ? 1000
            : tickMs,
      ),
      maxAttachmentBytes: attachments.integer('maxBytes'),
      maxImageBytes: attachments.integer('maxImageBytes'),
    );
  }

  /// Largest frame in bytes.
  final int maxPayload;

  /// A `tick` event arrives at least this often.
  final Duration tickInterval;

  /// Largest attachment before base64 encoding.
  final int? maxAttachmentBytes;
  final int? maxImageBytes;
}

/// What `main` means on this gateway.
@immutable
final class SessionDefaults {
  const SessionDefaults({
    this.defaultAgentId = 'main',
    this.mainSessionKey = 'agent:main:main',
  });

  factory SessionDefaults.fromJson(JsonMap json) {
    final agentId = json.text('defaultAgentId') ?? 'main';
    return SessionDefaults(
      defaultAgentId: agentId,
      mainSessionKey:
          json.text('mainSessionKey') ??
          'agent:$agentId:${json.text('mainKey') ?? 'main'}',
    );
  }

  final String defaultAgentId;

  /// Full key of the main session.
  final String mainSessionKey;
}
