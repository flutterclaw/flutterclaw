import 'package:meta/meta.dart';

/// A device that joined the gateway as a node, as the app shows it.
@immutable
final class NodeSummary {
  const NodeSummary({
    required this.nodeId,
    required this.name,
    required this.platform,
    required this.isConnected,
    required this.commands,
    this.pendingRequestId,
    this.pendingCommands = const [],
    this.approvedAt,
    this.lastSeenAt,
  });

  final String nodeId;
  final String name;
  final String? platform;
  final bool isConnected;

  /// What the owner approved.
  final List<String> commands;

  /// Set while the node waits for an answer about what it offers.
  final String? pendingRequestId;

  /// What it would be allowed to do after a yes.
  final List<String> pendingCommands;
  final DateTime? approvedAt;
  final DateTime? lastSeenAt;

  bool get isWaiting => pendingRequestId != null;
}

/// The devices that joined as nodes, and the owner's say about them.
///
/// Some commands, such as taking a photo, stay off until they are named in the
/// setting `gateway.nodes.commands.allow`.
abstract interface class NodeDirectory {
  List<NodeSummary> get nodes;

  /// Fires when [nodes] may have changed.
  Stream<void> get changes;

  /// False when there is no such open request.
  bool approve(String requestId);

  bool reject(String requestId);

  bool rename(String nodeId, String name);

  /// Forgets the node and ends what it may do as one. A device that was only a
  /// node is signed out. False when there is no such node.
  bool remove(String nodeId);
}
