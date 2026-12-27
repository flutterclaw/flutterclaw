import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

/// How a client got access.
enum ClientKind {
  /// Its user signed in from a browser and the owner approved it here.
  login,

  /// It uses an access key the owner created here.
  accessKey,

  /// Another agent. Its key works on the API server only.
  peerKey,

  /// An OpenClaw device, known by its key pair.
  device,
}

/// The identity of an OpenClaw device.
@immutable
final class DeviceFacts {
  const DeviceFacts({
    required this.deviceId,
    required this.publicKey,
    this.clientId,
    this.platform,
    this.family,
    this.model,
    this.roles = const {},
  });

  factory DeviceFacts.fromJson(JsonMap json) => DeviceFacts(
    deviceId: json.requireStr('device_id'),
    publicKey: json.requireStr('public_key'),
    clientId: json.str('client_id'),
    platform: json.str('platform'),
    family: json.str('family'),
    model: json.str('model'),
    roles: {
      for (final e in (json.object('roles') ?? const {}).entries)
        e.key: [
          if (e.value case final List<Object?> scopes)
            for (final scope in scopes)
              if (scope is String) scope,
        ],
    },
  );

  /// Hex SHA-256 of the raw public key.
  final String deviceId;

  /// Raw Ed25519 key in unpadded base64url.
  final String publicKey;

  /// The identifier of the program in the OpenClaw protocol.
  final String? clientId;
  final String? platform;
  final String? family;
  final String? model;

  /// Approved scopes by role: `operator`, `node`.
  final Map<String, List<String>> roles;

  DeviceFacts withRole(String role, List<String> scopes) => DeviceFacts(
    deviceId: deviceId,
    publicKey: publicKey,
    clientId: clientId,
    platform: platform,
    family: family,
    model: model,
    roles: {...roles, role: List.unmodifiable(scopes)},
  );

  JsonMap toJson() => withoutNulls({
    'device_id': deviceId,
    'public_key': publicKey,
    'client_id': clientId,
    'platform': platform,
    'family': family,
    'model': model,
    'roles': roles,
  });
}

/// A program that may connect to this phone, as the owner sees it in the
/// settings.
@immutable
final class ClientRecord {
  const ClientRecord({
    required this.id,
    required this.kind,
    required this.label,
    required this.createdAt,
    required this.canApprove,
    required this.canAdminister,
    this.lastUsedAt,
    this.address,
    this.app,
    this.device,
  });

  /// Stable for the life of the record. It scopes idempotency keys, so a client
  /// that reconnects can safely repeat its requests.
  final String id;
  final ClientKind kind;

  /// Chosen by the owner, or a guess such as "Chrome on macOS".
  final String label;
  final DateTime createdAt;
  final DateTime? lastUsedAt;

  /// Where it connected from last.
  final String? address;

  /// Name and version the client reports about itself. Not to be trusted.
  final String? app;

  /// Whether it may answer approval requests of the agent.
  final bool canApprove;

  /// Whether it may change agents, providers and settings.
  final bool canAdminister;

  /// Only for [ClientKind.device].
  final DeviceFacts? device;

  bool get isPeer => kind == ClientKind.peerKey;

  /// [isOnThisPhone] says whether it connected from this phone.
  Principal principal({bool isOnThisPhone = false}) => Principal(
    id: 'client:$id',
    surface: isPeer ? Surface.peer : Surface.client,
    label: label,
    canApprove: canApprove && !isPeer,
    canAdminister: canAdminister && !isPeer,
    isOnThisPhone: isOnThisPhone,
  );

  ClientRecord copyWith({
    String? label,
    DateTime? lastUsedAt,
    String? address,
    String? app,
    bool? canApprove,
    bool? canAdminister,
    DeviceFacts? device,
  }) => ClientRecord(
    id: id,
    kind: kind,
    label: label ?? this.label,
    createdAt: createdAt,
    canApprove: canApprove ?? this.canApprove,
    canAdminister: canAdminister ?? this.canAdminister,
    lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    address: address ?? this.address,
    app: app ?? this.app,
    device: device ?? this.device,
  );
}

/// Somebody whose credential was checked.
@immutable
final class Caller {
  const Caller._(this.principal, this.client, this.expiresAt);

  factory Caller.of(
    ClientRecord client, {
    DateTime? expiresAt,
    bool isOnThisPhone = false,
  }) => Caller._(
    client.principal(isOnThisPhone: isOnThisPhone),
    client,
    expiresAt,
  );

  /// The person holding the phone, through the app itself.
  static const Caller app = Caller._(Principal.owner, null, null);

  /// On whose behalf the runtime acts.
  final Principal principal;

  /// Null for the app itself.
  final ClientRecord? client;

  /// When the credential stops working; null when it does not.
  final DateTime? expiresAt;

  bool get isApp => client == null;

  /// Stable id of the client; `app` for the app itself.
  String get id => client?.id ?? 'app';
}
