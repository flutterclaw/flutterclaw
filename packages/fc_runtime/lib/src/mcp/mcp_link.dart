import '../api/mcp_server.dart';
import 'mcp_client.dart';

/// The connection to one server and what is known about it.
final class McpLink {
  McpLink(this.client, this.identity);

  final McpClient client;

  /// `McpSettings.identityOf` the server the connection was made for.
  final String identity;
  McpConnectionState state = McpConnectionState.off;
  String? error;

  /// What a program is doing before it can answer.
  McpStep? step;

  /// What clients were told last.
  (McpConnectionState, String?) shown = (McpConnectionState.off, null);

  /// The listing under way.
  Future<void>? refresh;
  int failures = 0;
  DateTime? _failedAt;

  void failed(DateTime now) {
    failures++;
    _failedAt = now;
  }

  /// Whether to leave the server alone after failures: one minute after the
  /// first, longer after each, half an hour at most.
  bool isResting(DateTime now) {
    final failedAt = _failedAt;
    if (failures == 0 || failedAt == null) return false;
    final minutes = failures > 5 ? 30 : 1 << (failures - 1);
    return now.difference(failedAt) < Duration(minutes: minutes);
  }
}
