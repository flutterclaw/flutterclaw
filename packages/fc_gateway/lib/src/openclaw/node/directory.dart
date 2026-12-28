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
    this.sensitive = const {},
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

  /// What it offers of the commands that stay off until the owner allows them,
  /// such as taking a photo, and whether they are allowed.
  final Map<String, bool> sensitive;
  final DateTime? approvedAt;
  final DateTime? lastSeenAt;

  bool get isWaiting => pendingRequestId != null;
}

/// The devices that joined as nodes, and the owner's say about them.
///
/// Some commands, such as taking a photo, stay off until the owner allows them
/// with [allow].
abstract interface class NodeDirectory {
  List<NodeSummary> get nodes;

  /// Fires when [nodes] may have changed.
  Stream<void> get changes;

  /// False when there is no such open request.
  bool approve(String requestId);

  bool reject(String requestId);

  /// Allows or refuses one of [NodeSummary.sensitive], for every node, since the
  /// setting `gateway.nodes.commands` knows no single ones. The yes is also the
  /// approval for this node, which is not asked for a second time.
  Future<void> allow(String nodeId, String command, {required bool isAllowed});

  bool rename(String nodeId, String name);

  /// Forgets the node and ends what it may do as one. A device that was only a
  /// node is signed out. False when there is no such node.
  bool remove(String nodeId);
}
