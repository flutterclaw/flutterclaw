import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'system.dart';

/// A phone, desktop or browser that is or wants to be paired.
@immutable
final class PairedDevice {
  const PairedDevice({
    required this.deviceId,
    this.requestId,
    this.displayName,
    this.platform,
    this.deviceFamily,
    this.clientId,
    this.roles = const [],
    this.scopes = const [],
    this.isConnected = false,
    this.lastSeenAt,
  });

  factory PairedDevice.fromJson(JsonMap json) => PairedDevice(
    deviceId: json.requireStr('deviceId'),
    requestId: json.text('requestId'),
    displayName: json.text('label') ?? json.text('displayName'),
    platform: json.text('platform'),
    deviceFamily: json.text('deviceFamily'),
    clientId: json.text('clientId'),
    roles: json['roles'] is List ? json.strings('roles') : [?json.text('role')],
    scopes: json.strings('scopes'),
    isConnected: json.flag('connected'),
    lastSeenAt: readMs(json, 'lastSeenAtMs'),
  );

  final String deviceId;

  /// Set for a pending request; approve or reject it by this id.
  final String? requestId;
  final String? displayName;
  final String? platform;
  final String? deviceFamily;
  final String? clientId;
  final List<String> roles;
  final List<String> scopes;
  final bool isConnected;
  final DateTime? lastSeenAt;

  bool get isPending => requestId != null;
}

/// All devices of a gateway.
@immutable
final class DeviceList {
  const DeviceList({required this.pending, required this.paired});

  factory DeviceList.fromJson(JsonMap json) => DeviceList(
    pending: _read(json, 'pending'),
    paired: _read(json, 'paired'),
  );

  final List<PairedDevice> pending;
  final List<PairedDevice> paired;

  static List<PairedDevice> _read(JsonMap json, String key) => [
    for (final d in json.objects(key))
      if (d.text('deviceId') != null) PairedDevice.fromJson(d),
  ];
}

/// A device that offers commands to agents.
@immutable
final class NodeInfo {
  const NodeInfo({
    required this.nodeId,
    this.displayName,
    this.platform,
    this.caps = const [],
    this.commands = const [],
    this.permissions = const {},
    this.pendingRequestId,
    this.pendingCommands = const [],
    this.isConnected = false,
    this.lastSeenAt,
  });

  factory NodeInfo.fromJson(JsonMap json) => NodeInfo(
    nodeId: json.requireStr('nodeId'),
    displayName: json.text('displayName'),
    platform: json.text('platform'),
    caps: json.strings('caps'),
    commands: json.strings('commands'),
    permissions: {
      for (final e in (json.object('permissions') ?? const {}).entries)
        if (e.value case final bool granted) e.key: granted,
    },
    pendingRequestId: json.text('pendingRequestId') ?? json.text('requestId'),
    pendingCommands: json.strings('pendingDeclaredCommands'),
    isConnected: json.flag('connected'),
    lastSeenAt: readMs(json, 'lastSeenAtMs'),
  );

  final String nodeId;
  final String? displayName;
  final String? platform;

  /// What the owner has approved, not what the node declares.
  final List<String> caps;
  final List<String> commands;
  final Map<String, bool> permissions;

  /// Set while new commands of the node wait for approval.
  final String? pendingRequestId;
  final List<String> pendingCommands;
  final bool isConnected;
  final DateTime? lastSeenAt;
}

/// A fresh setup code, as the gateway returns it.
@immutable
final class CreatedSetupCode {
  const CreatedSetupCode({
    required this.code,
    this.gatewayUrl,
    this.expiresAt,
    this.qrDataUrl,
  });

  factory CreatedSetupCode.fromJson(JsonMap json) => CreatedSetupCode(
    code: json.requireStr('setupCode'),
    gatewayUrl: json.text('gatewayUrl'),
    expiresAt: readMs(json, 'expiresAtMs'),
    qrDataUrl: json.text('qrDataUrl'),
  );

  /// Secret until it is used or expires.
  final String code;
  final String? gatewayUrl;
  final DateTime? expiresAt;

  /// The QR code as a `data:` URL, if it was asked for.
  final String? qrDataUrl;
}
