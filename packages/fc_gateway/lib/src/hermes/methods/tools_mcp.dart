import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/session_info.dart';
import '../rest/views/mcp_input.dart';
import '../rest/views/mcp_view.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';

/// `mcp.servers.*` and `reload.mcp`: the tool servers of the phone.
void addMcpMethods(MethodTable table) {
  const named = {'name': Param.text};
  table
    ..add(
      'mcp.servers.list',
      family: MethodFamily.shared,
      handler: (call) => {
        'servers': [for (final server in _servers(call)) _summary(server)],
      },
    )
    ..add('mcp.servers.status', family: MethodFamily.shared, handler: _status)
    ..add(
      'mcp.servers.test',
      family: MethodFamily.shared,
      required: named,
      optional: {'refresh': Param.flag},
      needsAdmin: true,
      handler: _test,
    )
    ..add(
      'mcp.servers.add',
      family: MethodFamily.shared,
      required: named,
      optional: {
        'preset': Param.text,
        'config': Param.object,
        'bearer_token': Param.text,
      },
      needsAdmin: true,
      handler: _add,
    )
    ..add(
      'mcp.servers.remove',
      family: MethodFamily.shared,
      required: named,
      needsAdmin: true,
      handler: _remove,
    )
    ..add(
      'mcp.servers.set_api_key',
      family: MethodFamily.shared,
      required: {'name': Param.text, 'value': Param.text},
      optional: {'env_var': Param.text},
      needsAdmin: true,
      handler: _setKey,
    )
    ..add(
      'reload.mcp',
      family: MethodFamily.shared,
      optional: {
        'session_id': Param.text,
        'confirm': Param.flag,
        'always': Param.flag,
        'answer': Param.text,
        'rev': Param.text,
      },
      needsAdmin: true,
      handler: _reload,
    );
}

List<McpServer> _servers(HermesCall call) =>
    [...call.runtime.mcp.servers]..sort((a, b) => a.name.compareTo(b.name));

McpServer _named(HermesCall call) {
  final name = call.text('name').trim();
  return call.runtime.mcp.servers
          .where((server) => server.name == name)
          .firstOrNull ??
      (throw RpcError(4064, "server '$name' not found"));
}

/// The REST row, whose `env` is a list of names here.
JsonMap _summary(McpServer server) => {
  ...mcpServerRow(server),
  'env': [...?server.program?.variables],
  'oauth_tokens_present': null,
};

JsonMap _status(HermesCall call) => {
  'servers': [
    for (final server in _servers(call))
      {
        'name': server.name,
        'transport': mcpTransport(server),
        'tools': server.toolCount,
        'connected':
            server.isEnabled && server.state == McpConnectionState.ready,
        'disabled': !server.isEnabled,
        'status': mcpServerStatus(server)['status'],
        'source': 'config',
        'plugin': null,
        'needs_auth': server.state == McpConnectionState.needsLogin,
      },
  ],
  'checked_at': call.context.clock.now().millisecondsSinceEpoch,
};

Future<JsonMap> _test(HermesCall call) async {
  var server = _named(call);
  if (server.isEnabled) {
    server = await call.runtime.mcp.reconnect(server.name);
  }
  final result = mcpTestResult(call.runtime, server);
  return {
    'ok': result['ok'],
    'tools': result['tools'],
    'error': result['error'],
    'oauth_needed': server.state == McpConnectionState.needsLogin,
    'oauth_tokens_present': null,
  };
}

Future<JsonMap> _add(HermesCall call) async {
  if (call.optText('preset')?.isNotEmpty ?? false) {
    throw RpcError(
      5024,
      call.runtime.say('The phone knows no servers by name. Give its address.'),
    );
  }
  final name = call.text('name').trim();
  if (call.runtime.mcp.servers.any((server) => server.name == name)) {
    throw RpcError(4090, "server '$name' already exists");
  }
  final input = McpInput.read(name, {
    ...?call.optObject('config'),
    'bearer_token': ?call.optText('bearer_token'),
  }, call.runtime.say);
  final saved = await call.runtime.mcp.save(
    input.server,
    credential: input.token,
    headers: input.headers,
  );
  return {'ok': true, 'name': saved.name, 'server': _summary(saved)};
}

Future<JsonMap> _remove(HermesCall call) async {
  final name = call.text('name').trim();
  final exists = call.runtime.mcp.servers.any((server) => server.name == name);
  if (exists) await call.runtime.mcp.remove(name);
  return {'ok': true, 'removed': exists};
}

Future<JsonMap> _setKey(HermesCall call) async {
  final server = _named(call);
  final value = call.text('value').trim();
  if (value.isEmpty) throw const RpcError(4001, 'value is required');
  final saved = await call.runtime.mcp.save(server, credential: value);
  return {
    'ok': true,
    'name': saved.name,
    // The token goes to the keystore, not into a variable.
    'env_var': '',
    'server': _summary(saved),
  };
}

Future<JsonMap> _reload(HermesCall call) async {
  if (call.has('session_id')) call.session();
  final unavailable = <String>[];
  for (final server in [...call.runtime.mcp.servers]) {
    if (!server.isEnabled) continue;
    final now = await call.runtime.mcp.reconnect(server.name);
    final isComing = const {
      McpConnectionState.ready,
      McpConnectionState.connecting,
    }.contains(now.state);
    if (!isComing) unavailable.add(now.name);
  }
  return {'status': 'reloaded', 'unavailable': unavailable};
}
