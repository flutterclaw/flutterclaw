import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show McpServer, ToolDescriptor;

export 'package:fc_runtime/fc_runtime.dart'
    show McpConnectionState, McpServer, ToolDescriptor;

/// Services on the internet, or at home, whose tools the agents of this phone
/// can use: MCP servers.
abstract interface class Services {
  Live<List<McpServer>> get all;

  /// What the service [name] offers, whoever may use it, as it said last. Empty
  /// until it was reached once.
  Future<List<ToolDescriptor>> toolsOf(String name);

  /// Adds or changes a service and connects to it. Without a [credential] the
  /// stored one stays, unless the address is another one.
  Future<McpServer> save(McpServer service, {String? credential});

  /// Deletes the stored credential and connects without it.
  Future<McpServer> removeCredential(String name);

  Future<void> remove(String name);
  Future<McpServer> reconnect(String name);
}
