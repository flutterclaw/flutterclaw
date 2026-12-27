import 'package:fc_core/fc_core.dart';

import 'store.dart';
import 'surface.dart';

int? _ms(DateTime? at) => at?.millisecondsSinceEpoch;

List<String> _sorted(List<String> names) => [...names]..sort();

/// What a live connection adds to a stored node.
typedef LiveNode = ({
  NodeSurface effective,
  NodeDetails details,
  String? pathEnv,
  DateTime connectedAt,
});

/// One entry of `node.list` and the body of `node.describe`.
///
/// Without [showsPending] the open request is left out; the node itself still
/// learns its request id.
JsonMap nodeView(
  NodeRecord record,
  LiveNode? live, {
  bool showsPending = true,
  bool isSelf = false,
}) {
  final details = live?.details ?? record.details;
  final approved = record.approved;
  final caps = live?.effective.caps ?? approved?.caps ?? const <String>[];
  final commands =
      live?.effective.commands ?? approved?.commands ?? const <String>[];
  final pending = record.pending;
  return withoutNulls({
    'nodeId': record.nodeId,
    'displayName': record.name ?? details.displayName,
    'platform': details.platform,
    'version': details.version,
    'coreVersion': details.coreVersion,
    'uiVersion': details.uiVersion,
    'remoteIp': details.remoteIp,
    'clientId': details.clientId,
    'clientMode': details.clientMode,
    'deviceFamily': details.deviceFamily,
    'modelIdentifier': details.modelIdentifier,
    'pathEnv': live?.pathEnv,
    'caps': _sorted(caps),
    'commands': _sorted(commands),
    'sessionHost': false,
    'nodePluginTools': live == null ? null : const <Object?>[],
    'permissions': live == null
        ? approved?.permissions
        : live.effective.permissions,
    'approvalState': record.approvalState,
    'pendingRequestId': showsPending || isSelf ? pending?.requestId : null,
    if (showsPending && pending != null) ...{
      'pendingDeclaredCaps': _sorted(pending.surface.caps),
      'pendingDeclaredCommands': _sorted(pending.surface.commands),
      'pendingDeclaredPermissions': pending.surface.permissions,
    },
    'connectedAtMs': _ms(live?.connectedAt),
    'lastConnectedAtMs': _ms(record.lastConnectedAt),
    'lastDisconnectedAtMs': live == null
        ? _ms(record.lastDisconnectedAt)
        : null,
    'lastSeenAtMs': _ms(record.lastSeenAt),
    'lastSeenReason': record.lastSeenReason,
    'approvedAtMs': _ms(record.approvedAt),
    'hostStats': record.hostStats,
    'paired': true,
    'connected': live != null,
  });
}

/// The order of `node.list`: connected first, then by name.
int compareNodeViews(JsonMap a, JsonMap b) {
  final aOnline = a['connected'] == true;
  if (aOnline != (b['connected'] == true)) return aOnline ? -1 : 1;
  String name(JsonMap node) =>
      ((node['displayName'] ?? node['nodeId'])! as String).toLowerCase();
  final byName = name(a).compareTo(name(b));
  return byName != 0
      ? byName
      : (a['nodeId']! as String).compareTo(b['nodeId']! as String);
}

/// The open request of [record], as `node.pair.list` and `node.pair.requested`
/// carry it. The record must have one.
JsonMap pairingRequest(NodeRecord record) {
  final pending = record.pending!;
  final details = pending.details;
  return withoutNulls({
    'requestId': pending.requestId,
    'nodeId': record.nodeId,
    'clientId': details.clientId,
    'clientMode': details.clientMode,
    'displayName': record.name ?? details.displayName,
    'platform': details.platform,
    'version': details.version,
    'coreVersion': details.coreVersion,
    'uiVersion': details.uiVersion,
    'deviceFamily': details.deviceFamily,
    'modelIdentifier': details.modelIdentifier,
    'caps': pending.surface.caps,
    'commands': pending.surface.commands,
    'requiredApproveScopes': pending.requiredScopes,
    'permissions': pending.surface.permissions,
    'remoteIp': details.remoteIp,
    'ts': _ms(pending.requestedAt),
  });
}

/// An approved node, as `node.pair.list` and `node.pair.approve` carry it. The
/// record must have an approved surface.
JsonMap pairedNode(NodeRecord record) {
  final approved = record.approved!;
  final details = record.details;
  return withoutNulls({
    'nodeId': record.nodeId,
    'clientId': details.clientId,
    'clientMode': details.clientMode,
    'displayName': record.name ?? details.displayName,
    'platform': details.platform,
    'version': details.version,
    'coreVersion': details.coreVersion,
    'uiVersion': details.uiVersion,
    'deviceFamily': details.deviceFamily,
    'modelIdentifier': details.modelIdentifier,
    'caps': approved.caps,
    'commands': approved.commands,
    'permissions': approved.permissions,
    'createdAtMs': _ms(record.createdAt),
    'approvedAtMs': _ms(record.approvedAt),
    'lastSeenAtMs': _ms(record.lastSeenAt),
    'lastSeenReason': record.lastSeenReason,
  });
}
