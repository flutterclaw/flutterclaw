import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/mcp_input.dart';
import 'views/mcp_view.dart';

/// `/api/mcp/servers`: the tool servers the phone connects to.
void addMcpRoutes(RestContext rest) {
  // Read per request: routes are registered before anything is asked of it.
  McpService mcp() => rest.runtime.mcp;
  rest
    ..on('GET', '/api/mcp/servers', (_, _) {
      return HttpReply.json({
        'servers': [for (final server in mcp().servers) mcpServerRow(server)],
      });
    })
    ..admin('POST', '/api/mcp/servers', (request, _) => _add(rest, request))
    ..admin('PUT', '/api/mcp/servers', (request, _) => _replace(rest, request))
    ..admin('DELETE', '/api/mcp/servers/{name}', (_, args) async {
      await mcp().remove(_server(rest, args).name);
      return HttpReply.json(const {'ok': true});
    })
    ..admin('POST', '/api/mcp/servers/{name}/test', (_, args) async {
      final server = await mcp().reconnect(_server(rest, args).name);
      return HttpReply.json(mcpTestResult(rest.runtime, server));
    })
    ..admin('PUT', '/api/mcp/servers/{name}/enabled', (request, args) async {
      final body = await RestBody.read(request);
      final enabled = body.requireBoolean('enabled');
      final server = _server(rest, args);
      await mcp().save(server.copyWith(isEnabled: enabled));
      return HttpReply.json({
        'ok': true,
        'name': server.name,
        'enabled': enabled,
      });
    });
}

McpServer _server(RestContext rest, Map<String, String> args) {
  final name = args['name']!;
  return rest.runtime.mcp.servers
          .where((server) => server.name == name)
          .firstOrNull ??
      (throw RestError.notFound("Server '$name' not found"));
}

Future<HttpReply> _add(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final name = body.requireString('name').trim();
  if (rest.runtime.mcp.servers.any((server) => server.name == name)) {
    throw RestError(409, "Server '$name' already exists");
  }
  final wanted = McpInput.read(name, body.json, rest.runtime.say);
  final saved = await rest.runtime.mcp.save(
    wanted.server,
    credential: wanted.token,
    headers: wanted.headers,
  );
  return HttpReply.json(mcpServerRow(saved));
}

/// The editor of Desktop saves the whole list: what it leaves out is removed.
Future<HttpReply> _replace(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final mcp = rest.runtime.mcp;
  final existing = {for (final server in mcp.servers) server.name: server};
  final wanted = [
    for (final MapEntry(:key, :value) in body.requireMap('servers').entries)
      McpInput.read(
        key,
        asJsonMap(value) ??
            (throw RestError.badRequest("Server '$key' must be an object.")),
        rest.runtime.say,
        known: existing[key],
      ),
  ];
  for (final entry in wanted) {
    existing.remove(entry.server.name);
    await mcp.save(
      entry.server,
      credential: entry.token,
      headers: entry.headers,
    );
  }
  for (final name in existing.keys) {
    await mcp.remove(name);
  }
  return HttpReply.json(const {'ok': true});
}
