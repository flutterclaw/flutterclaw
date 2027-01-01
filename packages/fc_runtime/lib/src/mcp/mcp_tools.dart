import 'package:fc_core/fc_core.dart';

import '../api/mcp_server.dart';
import '../kernel/kernel.dart';
import 'mcp_catalog.dart';
import 'mcp_names.dart';
import 'mcp_resources.dart';
import 'mcp_results.dart';
import 'mcp_settings.dart';
import 'mcp_tool.dart';

/// Makes tools for the agents out of what the servers listed.
final class McpTools {
  McpTools(this._kernel, this._settings, this._catalog, this._call);

  final Kernel _kernel;
  final McpSettings _settings;
  final McpCatalog _catalog;
  final Future<JsonMap> Function(
    String server,
    McpToolDefinition definition,
    JsonMap arguments, {
    required CancelToken cancel,
    required void Function(JsonMap progress)? onProgress,
  })
  _call;

  /// Tools are kept, because cleaning a schema again for every listing would be
  /// wasted work.
  final Map<String, McpTool> _kept = {};

  /// The tools of [servers] as they were listed last, also of one that is
  /// turned off. A server that was never reached at its address has none.
  List<McpTool> of(Iterable<McpServer> servers) {
    final wanted = {for (final server in servers) server.name};
    final known = {
      // All servers in use take part, so that a name does not depend on who
      // asks.
      for (final server in _settings.servers)
        if (server.isEnabled || wanted.contains(server.name))
          server.name: _definitionsOf(server),
    };
    final names = nameMcpTools({
      for (final MapEntry(:key, :value) in known.entries)
        key: value.map((tool) => tool.name),
    });
    return [
      for (final server in servers)
        for (final definition in known[server.name]!)
          _toolOf(
            server,
            definition,
            names[server.name]![definition.name]!,
            reader: _known(server)?.hasResources ?? false
                ? names[server.name]![readResource.name]
                : null,
          ),
    ];
  }

  List<McpToolDefinition> _definitionsOf(McpServer server) =>
      _known(server)?.offered ?? const [];

  StoredTools? _known(McpServer server) =>
      _catalog.of(server.name, _settings.identityOf(server));

  McpTool _toolOf(
    McpServer server,
    McpToolDefinition definition,
    String name, {
    required String? reader,
  }) {
    final origin = McpSettings.originOf(server);
    final kept = _kept[name];
    if (kept != null &&
        kept.server == server.name &&
        kept.title == server.title &&
        kept.origin == origin &&
        kept.reader == reader &&
        identical(kept.definition, definition)) {
      return kept;
    }
    return _kept[name] = McpTool(
      name: name,
      server: server.name,
      title: server.title,
      origin: origin,
      definition: definition,
      results: McpResults(_kernel, server.name, reader: reader),
      call: (arguments, {required cancel, onProgress}) => _call(
        server.name,
        definition,
        arguments,
        cancel: cancel,
        onProgress: onProgress,
      ),
    );
  }
}
