import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/services.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';

/// The MCP servers whose tools the agents can use.
final class NodeServices implements Services {
  NodeServices(this._link);

  final NodeLink _link;

  late final Mirror<List<McpServer>> _all = Mirror(const [], _serversOf);

  List<Mirror<Object?>> get mirrors => [_all];

  static Stream<List<McpServer>> _serversOf(LocalNode node) =>
      mirrored(() => List.unmodifiable(node.runtime.mcp.servers), [
        catalogChanges(node, const {Catalog.tools, Catalog.config}),
      ]);

  @override
  Live<List<McpServer>> get all => _all.live;

  @override
  Future<List<ToolDescriptor>> toolsOf(String name) =>
      _link.read((node) => node.runtime.mcp.toolsFrom(name));

  @override
  Future<McpServer> save(
    McpServer service, {
    String? credential,
    Map<String, String> headers = const {},
  }) => _link.change(
    (node) => node.runtime.mcp.save(
      service,
      credential: credential,
      headers: headers,
    ),
  );

  @override
  Future<McpServer> saveProgram(
    McpServer service, {
    Map<String, String> values = const {},
  }) => _link.change(
    (node) => node.runtime.mcp.saveProgram(service, values: values),
  );

  @override
  Future<String> outputOf(String name) =>
      _link.read((node) => node.runtime.mcp.programOutput(name));

  @override
  Future<McpServer> removeCredential(String name) =>
      _link.change((node) => node.runtime.mcp.removeCredential(name));

  @override
  Future<void> remove(String name) =>
      _link.change((node) => node.runtime.mcp.remove(name));

  @override
  Future<McpServer> reconnect(String name) =>
      _link.change((node) => node.runtime.mcp.reconnect(name));
}
