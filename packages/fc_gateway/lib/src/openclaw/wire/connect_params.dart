import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'params.dart';

/// Versions of the protocol.
abstract final class ProtocolVersion {
  static const int current = 4;

  /// Oldest version accepted from a node.
  static const int oldestNode = 3;

  /// Oldest version accepted from a client that only looks whether somebody is
  /// there.
  static const int oldestProbe = 3;
}

/// What a client says about itself. Not to be trusted, except where the
/// signature of its device covers it.
@immutable
final class ClientInfo {
  const ClientInfo({
    required this.id,
    required this.mode,
    required this.version,
    required this.platform,
    this.displayName,
    this.deviceFamily,
    this.modelIdentifier,
    this.instanceId,
  });

  factory ClientInfo.read(Params params) {
    params.require(const ['id', 'version', 'platform', 'mode']);
    return ClientInfo(
      id: params.oneOf('id', ids)!,
      mode: params.oneOf('mode', modes)!,
      version: params.requireStr('version', max: 256),
      platform: params.requireStr('platform', max: 256),
      displayName: params.str('displayName', min: 1, max: 256),
      deviceFamily: params.str('deviceFamily', min: 1, max: 256),
      modelIdentifier: params.str('modelIdentifier', min: 1, max: 256),
      instanceId: params.str('instanceId', min: 1, max: 256),
    );
  }

  static const List<String> ids = [
    'webchat-ui',
    'openclaw-control-ui',
    'openclaw-browser-copilot',
    'openclaw-tui',
    'webchat',
    'cli',
    'gateway-client',
    'openclaw-macos',
    'openclaw-linux',
    'openclaw-ios',
    'openclaw-watchos',
    'openclaw-android',
    'node-host',
    'openclaw-worker',
    'test',
    'fingerprint',
    'openclaw-probe',
  ];

  static const List<String> modes = [
    'webchat',
    'cli',
    'ui',
    'backend',
    'node',
    'worker',
    'probe',
    'test',
  ];

  final String id;
  final String mode;
  final String version;
  final String platform;
  final String? displayName;
  final String? deviceFamily;
  final String? modelIdentifier;
  final String? instanceId;

  bool get isControlUi => id == 'openclaw-control-ui';

  bool get isTui => id == 'openclaw-tui';

  bool get isCli => id == 'cli' && mode == 'cli';

  /// The part of the command line client that calls on its own behalf.
  bool get isBackend => id == 'gateway-client' && mode == 'backend';

  bool get isProbe => mode == 'probe';

  /// What to call it on the screen of the phone.
  String get label =>
      displayName ??
      switch (id) {
        'cli' || 'gateway-client' || 'openclaw-probe' => 'OpenClaw CLI',
        'openclaw-tui' => 'OpenClaw TUI',
        'openclaw-control-ui' || 'webchat-ui' || 'webchat' => 'Control UI',
        'openclaw-macos' => 'OpenClaw for Mac',
        'openclaw-ios' => 'OpenClaw for iOS',
        'openclaw-android' => 'OpenClaw for Android',
        'node-host' => 'OpenClaw node',
        _ => 'OpenClaw client',
      };
}

/// The credentials in a `connect` request.
@immutable
final class ConnectAuth {
  const ConnectAuth({
    this.token,
    this.password,
    this.deviceToken,
    this.bootstrapToken,
  });

  factory ConnectAuth.read(Params? params) {
    if (params == null) return const ConnectAuth();
    return ConnectAuth(
      token: params.str('token'),
      password: params.str('password'),
      deviceToken: params.str('deviceToken'),
      bootstrapToken: params.str('bootstrapToken'),
    );
  }

  final String? token;
  final String? password;
  final String? deviceToken;
  final String? bootstrapToken;

  /// The credential that is part of the text the device signs. A password never
  /// is.
  String get signed => token ?? deviceToken ?? bootstrapToken ?? '';
}

/// How a device proves who it is.
@immutable
final class DeviceProof {
  const DeviceProof({
    required this.id,
    required this.publicKey,
    required this.signature,
    required this.signedAt,
    this.nonce,
  });

  factory DeviceProof.read(Params params) {
    params.require(const ['id', 'publicKey', 'signature', 'signedAt', 'nonce']);
    return DeviceProof(
      id: params.requireStr('id', max: 256),
      publicKey: params.requireStr('publicKey', max: 1024),
      signature: params.requireStr('signature', max: 1024),
      signedAt: params.integer('signedAt', min: 0)!,
      nonce: params.requireStr('nonce', max: 256),
    );
  }

  final String id;
  final String publicKey;
  final String signature;

  /// Epoch milliseconds, on the clock of the server.
  final int signedAt;
  final String? nonce;
}

/// A `connect` request.
@immutable
final class ConnectParams {
  const ConnectParams({
    required this.minProtocol,
    required this.maxProtocol,
    required this.client,
    required this.role,
    required this.auth,
    this.scopes = const [],
    this.caps = const {},
    this.commands = const [],
    this.permissions = const {},
    this.declared = const {},
    this.device,
    this.locale,
    this.userAgent,
  });

  factory ConnectParams.read(Object? raw) {
    final params = Params.ofRequest('connect', raw);
    params.require(const ['minProtocol', 'maxProtocol', 'client']);
    final device = params.object('device');
    return ConnectParams(
      minProtocol: params.integer('minProtocol', min: 1)!,
      maxProtocol: params.integer('maxProtocol', min: 1)!,
      client: ClientInfo.read(params.object('client')!),
      role: params.str('role', min: 1, max: 64) ?? 'operator',
      auth: ConnectAuth.read(params.object('auth')),
      scopes: List.unmodifiable(
        params.strings('scopes', max: 64) ?? const <String>[],
      ),
      caps: {...?params.strings('caps', max: 256)},
      commands: List.unmodifiable(
        params.strings('commands', max: 512) ?? const <String>[],
      ),
      permissions: {
        for (final MapEntry(:key, :value)
            in (params.object('permissions')?.values ?? const {}).entries)
          if (value is bool) key: value,
      },
      declared: params.values,
      device: device == null ? null : DeviceProof.read(device),
      locale: params.str('locale'),
      userAgent: params.str('userAgent'),
    );
  }

  final int minProtocol;
  final int maxProtocol;
  final ClientInfo client;

  /// As sent; only `operator` and `node` exist here.
  final String role;
  final ConnectAuth auth;

  /// Scopes the client asks for, in its order, which the signature covers.
  final List<String> scopes;

  /// Optional behavior the client understands.
  final Set<String> caps;

  /// Commands a node offers.
  final List<String> commands;

  /// Permissions of the operating system a node reports.
  final Map<String, bool> permissions;

  /// Every parameter as it was sent, for facts only nodes report.
  final JsonMap declared;
  final DeviceProof? device;
  final String? locale;
  final String? userAgent;

  bool get isNode => role == 'node';

  /// Whether this side and the client have a version in common.
  bool get isCompatible {
    const current = ProtocolVersion.current;
    if (maxProtocol >= current && minProtocol <= current) return true;
    if (client.isProbe) {
      return maxProtocol >= ProtocolVersion.oldestProbe &&
          minProtocol <= current;
    }
    return isNode &&
        client.mode == 'node' &&
        maxProtocol >= ProtocolVersion.oldestNode &&
        minProtocol <= ProtocolVersion.oldestNode;
  }
}
