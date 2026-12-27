import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'command_policy.dart';

/// Bounds on what one device may declare. Real nodes are far below them.
const int _maxEntries = 256;
const int _maxEntryLength = 128;

List<String> _names(Object? value) {
  if (value is! List<Object?>) return const [];
  final names = <String>{};
  for (final item in value) {
    if (names.length == _maxEntries) break;
    if (item is! String) continue;
    final name = item.trim();
    if (name.isNotEmpty && name.length <= _maxEntryLength) names.add(name);
  }
  return List.unmodifiable(names);
}

Map<String, bool>? _permissions(Object? value) {
  final map = asJsonMap(value);
  if (map == null) return null;
  final keys = [
    for (final entry in map.entries)
      if (entry.value is bool && entry.key.length <= _maxEntryLength) entry.key,
  ]..sort();
  if (keys.isEmpty) return null;
  return Map.unmodifiable({
    for (final key in keys.take(_maxEntries)) key: map[key]! as bool,
  });
}

String? _text(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty) return null;
  return text.length > 256 ? text.substring(0, 256) : text;
}

/// What identifies a node to a person.
@immutable
final class NodeDetails {
  const NodeDetails({
    this.displayName,
    this.platform,
    this.version,
    this.coreVersion,
    this.uiVersion,
    this.deviceFamily,
    this.modelIdentifier,
    this.clientId,
    this.clientMode,
    this.remoteIp,
  });

  factory NodeDetails.fromJson(JsonMap json) => NodeDetails(
    displayName: _text(json['displayName']),
    platform: _text(json['platform']),
    version: _text(json['version']),
    coreVersion: _text(json['coreVersion']),
    uiVersion: _text(json['uiVersion']),
    deviceFamily: _text(json['deviceFamily']),
    modelIdentifier: _text(json['modelIdentifier']),
    clientId: _text(json['clientId']),
    clientMode: _text(json['clientMode']),
    remoteIp: _text(json['remoteIp']),
  );

  final String? displayName;
  final String? platform;
  final String? version;
  final String? coreVersion;
  final String? uiVersion;
  final String? deviceFamily;
  final String? modelIdentifier;
  final String? clientId;
  final String? clientMode;
  final String? remoteIp;

  JsonMap toJson() => withoutNulls({
    'displayName': displayName,
    'platform': platform,
    'version': version,
    'coreVersion': coreVersion,
    'uiVersion': uiVersion,
    'deviceFamily': deviceFamily,
    'modelIdentifier': modelIdentifier,
    'clientId': clientId,
    'clientMode': clientMode,
    'remoteIp': remoteIp,
  });
}

/// What a node can do: capability names, command names and the state of the
/// operating system permissions.
@immutable
final class NodeSurface {
  const NodeSurface({
    this.caps = const [],
    this.commands = const [],
    this.permissions,
  });

  factory NodeSurface.fromJson(JsonMap json) => NodeSurface(
    caps: _names(json['caps']),
    commands: _names(json['commands']),
    permissions: _permissions(json['permissions']),
  );

  final List<String> caps;
  final List<String> commands;
  final Map<String, bool>? permissions;

  /// Whether approving this surface approved everything in [declared]. A
  /// permission that is off never needs approval.
  bool covers(NodeSurface declared) =>
      declared.commands.every(commands.contains) &&
      declared.caps.every(caps.contains) &&
      !(declared.permissions?.entries.any(
            (entry) => entry.value && permissions?[entry.key] != true,
          ) ??
          false);

  bool sameAs(NodeSurface other) {
    bool sameSet(List<String> a, List<String> b) =>
        a.length == b.length && a.toSet().containsAll(b);
    final mine = permissions ?? const {};
    final theirs = other.permissions ?? const {};
    return sameSet(caps, other.caps) &&
        sameSet(commands, other.commands) &&
        mine.length == theirs.length &&
        mine.entries.every((entry) => theirs[entry.key] == entry.value);
  }

  JsonMap toJson() => withoutNulls({
    'caps': caps,
    'commands': commands,
    'permissions': permissions,
  });
}

/// What a node may use of [declared] when [approved] is what the owner said
/// yes to.
NodeSurface effectiveSurface(NodeSurface? approved, NodeSurface declared) {
  if (approved != null && approved.covers(declared)) return declared;
  final permissions = <String, bool>{
    for (final entry in (declared.permissions ?? const {}).entries)
      if (!entry.value)
        entry.key: false
      else
        entry.key: ?approved?.permissions?[entry.key],
  };
  return NodeSurface(
    caps: [
      for (final cap in declared.caps)
        if (approved?.caps.contains(cap) ?? false) cap,
    ],
    commands: [
      for (final command in declared.commands)
        if (approved?.commands.contains(command) ?? false) command,
    ],
    permissions: permissions.isEmpty ? null : permissions,
  );
}

/// What a node says about itself when it connects.
@immutable
final class NodeDeclaration {
  const NodeDeclaration({
    required this.nodeId,
    this.details = const NodeDetails(),
    this.surface = const NodeSurface(),
    this.pathEnv,
  });

  /// Reads the parameters of the `connect` request. [nodeId] is the identity
  /// the handshake verified, never the one the parameters claim.
  factory NodeDeclaration.ofConnect(
    String nodeId,
    JsonMap connect, {
    String? remoteIp,
  }) {
    final client = asJsonMap(connect['client']) ?? const {};
    return NodeDeclaration(
      nodeId: nodeId,
      details: NodeDetails.fromJson({
        ...client,
        'clientId': client['id'],
        'clientMode': client['mode'],
        'coreVersion': connect['coreVersion'],
        'uiVersion': connect['uiVersion'],
        'remoteIp': remoteIp,
      }),
      surface: NodeSurface.fromJson(connect),
      pathEnv: _text(connect['pathEnv']),
    );
  }

  final String nodeId;
  final NodeDetails details;
  final NodeSurface surface;
  final String? pathEnv;
}

/// A surface that waits for the owner.
@immutable
final class PendingSurface {
  const PendingSurface({
    required this.requestId,
    required this.surface,
    required this.details,
    required this.requestedAt,
  });

  final String requestId;
  final NodeSurface surface;
  final NodeDetails details;
  final DateTime requestedAt;

  List<String> get requiredScopes => pairApprovalScopes(surface.commands);
}

/// The outcome of looking at a new connection.
@immutable
final class Reconciliation {
  const Reconciliation({
    required this.declared,
    required this.effective,
    required this.pending,
    required this.isNewRequest,
    required this.isAutoApproved,
    required this.approved,
  });

  /// What the node offered and the policy lets it offer.
  final NodeSurface declared;
  final NodeSurface effective;

  /// What is approved after this connection.
  final NodeSurface? approved;

  /// The open request after this connection.
  final PendingSurface? pending;

  /// Whether [pending] has to be announced.
  final bool isNewRequest;

  /// Whether the first surface of the node was approved on the spot.
  final bool isAutoApproved;
}

/// Compares what a node offers now with what was approved before.
///
/// [isPairedWithoutAsking] says the device paired with a setup code, so the
/// owner already agreed to what it is: its first surface needs no second
/// question. A request for the same surface keeps its id.
Reconciliation reconcile({
  required NodeDeclaration declaration,
  required CommandPolicy policy,
  required NodeSurface? approved,
  required PendingSurface? pending,
  required DateTime now,
  required String Function() newRequestId,
  bool isPairedWithoutAsking = false,
}) {
  final raw = declaration.surface;
  final traits = NodeTraits(
    platform: declaration.details.platform,
    deviceFamily: declaration.details.deviceFamily,
    caps: raw.caps,
    commands: raw.commands,
  );
  final allowed = policy.declarable(traits);
  final commands = [
    for (final command in raw.commands)
      if (allowed.contains(command)) command,
  ];
  final declared = NodeSurface(
    caps: CommandPolicy.fulfilledCaps(
      raw.caps,
      admitted: commands.toSet(),
      withheld: {
        for (final command in raw.commands)
          if (!allowed.contains(command)) command,
      },
    ),
    commands: commands,
    permissions: raw.permissions,
  );

  Reconciliation done(
    NodeSurface? approvedNow,
    PendingSurface? open, {
    bool isNew = false,
    bool isAuto = false,
  }) => Reconciliation(
    declared: declared,
    effective: effectiveSurface(approvedNow, declared),
    approved: approvedNow,
    pending: open,
    isNewRequest: isNew,
    isAutoApproved: isAuto,
  );

  if (approved != null && approved.covers(declared)) {
    return done(approved, null);
  }
  if (approved == null && isPairedWithoutAsking) {
    return done(declared, null, isAuto: true);
  }
  final isSame = pending != null && pending.surface.sameAs(declared);
  return done(
    approved,
    PendingSurface(
      requestId: isSame ? pending.requestId : newRequestId(),
      surface: declared,
      details: declaration.details,
      requestedAt: now,
    ),
    isNew: !isSame,
  );
}
