import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A server as `GET /api/mcp/servers` lists it. The phone reaches servers over
/// HTTP only, and never tells the token it sends them.
JsonMap mcpServerRow(McpServer server) => {
  'name': server.name,
  'transport': 'http',
  'url': redactSecrets('${server.url.replace(userInfo: '')}'),
  'command': null,
  'args': <String>[],
  'env': <String, Object?>{},
  'auth': server.hasCredential ? 'header' : null,
  'enabled': server.isEnabled,
  'tools': null,
  'source': 'config',
  'plugin': null,
};

/// The answer of a connection test: the tools the server offers.
JsonMap mcpTestResult(ClawRuntime runtime, McpServer server) {
  if (server.state != McpConnectionState.ready) {
    return {
      'ok': false,
      'error':
          server.error ??
          (server.state == McpConnectionState.needsLogin
              ? runtime.say('The server asks to sign in.')
              : runtime.say('The server is not connected.')),
      'tools': <Object?>[],
    };
  }
  final agent = runtime.agents.defaultAgent;
  return {
    'ok': true,
    'tools': [
      for (final tool in runtime.tools.toolsOf(agent.id))
        if (tool.descriptor.toolset == 'mcp-${server.name}')
          {
            'name': tool.descriptor.name,
            'description': tool.descriptor.description,
          },
    ],
  };
}
