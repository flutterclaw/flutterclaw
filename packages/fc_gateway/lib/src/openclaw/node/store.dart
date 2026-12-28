import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'surface.dart';

final Logger _log = Logger('fc.gateway.openclaw.nodes');

/// Everything remembered about one node.
@immutable
final class NodeRecord {
  const NodeRecord({
    required this.nodeId,
    this.details = const NodeDetails(),
    this.name,
    this.approved,
    this.pending,
    this.createdAt,
    this.approvedAt,
    this.lastConnectedAt,
    this.lastDisconnectedAt,
    this.lastSeenAt,
    this.lastSeenReason,
    this.hostStats,
  });

  factory NodeRecord.fromJson(JsonMap json) {
    DateTime? at(String key) => switch (json[key]) {
      final int ms => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      _ => null,
    };
    final pending = asJsonMap(json['pending']);
    return NodeRecord(
      nodeId: json['nodeId']! as String,
      details: NodeDetails.fromJson(asJsonMap(json['details']) ?? const {}),
      name: json['name'] as String?,
      approved: switch (asJsonMap(json['approved'])) {
        final surface? => NodeSurface.fromJson(surface),
        null => null,
      },
      pending: pending == null
          ? null
          : PendingSurface(
              requestId: pending['requestId']! as String,
              surface: NodeSurface.fromJson(asJsonMap(pending['surface'])!),
              details: NodeDetails.fromJson(asJsonMap(pending['details'])!),
              requestedAt: DateTime.fromMillisecondsSinceEpoch(
                pending['requestedAt']! as int,
                isUtc: true,
              ),
            ),
      createdAt: at('createdAt'),
      approvedAt: at('approvedAt'),
      lastConnectedAt: at('lastConnectedAt'),
      lastDisconnectedAt: at('lastDisconnectedAt'),
      lastSeenAt: at('lastSeenAt'),
      lastSeenReason: json['lastSeenReason'] as String?,
      hostStats: asJsonMap(json['hostStats']),
    );
  }

  /// The id of the device.
  final String nodeId;

  /// As the node described itself last.
  final NodeDetails details;

  /// Given by the owner. It wins over what the node calls itself.
  final String? name;
  final NodeSurface? approved;
  final PendingSurface? pending;
  final DateTime? createdAt;
  final DateTime? approvedAt;
  final DateTime? lastConnectedAt;
  final DateTime? lastDisconnectedAt;
  final DateTime? lastSeenAt;
  final String? lastSeenReason;

  /// Load and memory of a node host, as it reported them.
  final JsonMap? hostStats;

  String get displayName => name ?? details.displayName ?? nodeId;

  /// The state of the approval, as `node.list` names it.
  String get approvalState => switch ((approved != null, pending != null)) {
    (true, false) => 'approved',
    (false, true) => 'pending-approval',
    (true, true) => 'pending-reapproval',
    (false, false) => 'unapproved',
  };

  /// The record after the owner said yes to the open request.
  NodeRecord approve(DateTime now) => pending == null
      ? this
      : _copy(
          approved: () => pending!.surface,
          pending: () => null,
          createdAt: createdAt ?? now,
          approvedAt: now,
        );

  /// The record after the owner allowed one more [command] of an approved node,
  /// and [caps], which it brings back.
  NodeRecord allow(String command, Set<String> caps) => switch (approved) {
    null => this,
    final surface => _copy(
      approved: () => NodeSurface(
        caps: {...surface.caps, ...caps}.toList(),
        commands: {...surface.commands, command}.toList(),
        permissions: surface.permissions,
      ),
    ),
  };

  NodeRecord rejectPending() => _copy(pending: () => null);

  NodeRecord rename(String newName) => _copy(name: newName);

  NodeRecord connected(NodeDetails as, DateTime now) => _copy(
    details: as,
    lastConnectedAt: now,
    lastSeenAt: now,
    lastSeenReason: 'connect',
  );

  NodeRecord disconnected(DateTime now) => _copy(lastDisconnectedAt: now);

  NodeRecord seen(DateTime now, String reason) =>
      _copy(lastSeenAt: now, lastSeenReason: reason);

  NodeRecord withHostStats(JsonMap stats) => _copy(hostStats: stats);

  /// The record with the outcome of a new connection.
  NodeRecord reconciled(Reconciliation result, DateTime now) => _copy(
    approved: () => result.approved,
    pending: () => result.pending,
    createdAt: result.isAutoApproved ? (createdAt ?? now) : createdAt,
    approvedAt: result.isAutoApproved ? now : approvedAt,
  );

  NodeRecord _copy({
    NodeDetails? details,
    String? name,
    NodeSurface? Function()? approved,
    PendingSurface? Function()? pending,
    DateTime? createdAt,
    DateTime? approvedAt,
    DateTime? lastConnectedAt,
    DateTime? lastDisconnectedAt,
    DateTime? lastSeenAt,
    String? lastSeenReason,
    JsonMap? hostStats,
  }) => NodeRecord(
    nodeId: nodeId,
    details: details ?? this.details,
    name: name ?? this.name,
    approved: approved == null ? this.approved : approved(),
    pending: pending == null ? this.pending : pending(),
    createdAt: createdAt ?? this.createdAt,
    approvedAt: approvedAt ?? this.approvedAt,
    lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
    lastDisconnectedAt: lastDisconnectedAt ?? this.lastDisconnectedAt,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    lastSeenReason: lastSeenReason ?? this.lastSeenReason,
    hostStats: hostStats ?? this.hostStats,
  );

  JsonMap toJson() => withoutNulls({
    'nodeId': nodeId,
    'details': details.toJson(),
    'name': name,
    'approved': approved?.toJson(),
    'pending': switch (pending) {
      final open? => {
        'requestId': open.requestId,
        'surface': open.surface.toJson(),
        'details': open.details.toJson(),
        'requestedAt': open.requestedAt.millisecondsSinceEpoch,
      },
      null => null,
    },
    'createdAt': createdAt?.millisecondsSinceEpoch,
    'approvedAt': approvedAt?.millisecondsSinceEpoch,
    'lastConnectedAt': lastConnectedAt?.millisecondsSinceEpoch,
    'lastDisconnectedAt': lastDisconnectedAt?.millisecondsSinceEpoch,
    'lastSeenAt': lastSeenAt?.millisecondsSinceEpoch,
    'lastSeenReason': lastSeenReason,
    'hostStats': hostStats,
  });
}

/// The nodes the gateway knows, kept in the runtime's key-value storage.
///
/// Read once, then written through. Only one object may use the prefix at a
/// time.
final class NodeStore {
  NodeStore(this._storage);

  static const String _prefix = 'openclaw.node.';

  final KeyValueStore _storage;

  late final Map<String, NodeRecord> _records = _load();

  Iterable<NodeRecord> get all => _records.values;

  NodeRecord? find(String nodeId) => _records[nodeId];

  NodeRecord? findByRequest(String requestId) {
    for (final record in _records.values) {
      if (record.pending?.requestId == requestId) return record;
    }
    return null;
  }

  void save(NodeRecord record) {
    _storage.write('$_prefix${record.nodeId}', jsonEncode(record.toJson()));
    _records[record.nodeId] = record;
  }

  void remove(String nodeId) {
    _storage.write('$_prefix$nodeId', null);
    _records.remove(nodeId);
  }

  Map<String, NodeRecord> _load() {
    final records = <String, NodeRecord>{};
    for (final entry in _storage.readAll(_prefix).entries) {
      try {
        final record = NodeRecord.fromJson(tryDecodeJsonObject(entry.value)!);
        records[record.nodeId] = record;
      } on Object catch (error) {
        // A record that cannot be read costs one approval, not the gateway.
        _log.warning('A stored node is unreadable: ${error.runtimeType}');
      }
    }
    return records;
  }
}
