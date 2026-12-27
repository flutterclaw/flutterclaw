import 'package:fc_core/fc_core.dart';

/// The socket of a connected node, as far as the node code needs it.
abstract interface class NodeLink {
  String get connId;

  /// Sends an event to this node only. It carries no sequence number.
  void send(String event, JsonMap payload);

  /// Closes the socket. The connection then reports itself as gone.
  void close(String reason);
}
