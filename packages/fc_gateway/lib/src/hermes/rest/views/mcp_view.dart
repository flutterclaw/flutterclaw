import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A server as `GET /api/mcp/servers` lists it. The phone never tells the token
/// it sends to one, nor the values of the variables of a program.
JsonMap mcpServerRow(McpServer server) => {
  'name': server.name,
  'transport': mcpTransport(server),
  'url': switch (server.url) {
    final url? => redactSecrets('${url.replace(userInfo: '')}'),
    null => null,
  },
  ...mcpProgramRow(server.program),
  'auth': server.url != null && server.hasCredential ? 'header' : null,
  'enabled': server.isEnabled,
  'tools': null,
  'source': 'config',
  'plugin': null,
};

String mcpTransport(McpServer server) =>
    server.program == null ? 'http' : 'stdio';

/// What is started, in the words of a configuration of Hermes. Variables are
/// references, because their values are in the keychain.
JsonMap mcpProgramRow(McpProgram? program) => {
  'command': program?.command,
  'args': [
    for (final argument in program?.arguments ?? const <String>[])
      redactSecrets(argument),
  ],
  'env': <String, Object?>{
    for (final name in program?.variables ?? const <String>{})
      name: '\${$name}',
  },
};

/// The answer of a connection test: the tools the server offers.
JsonMap mcpTestResult(ClawRuntime runtime, McpServer server) {
  if (server.state != McpConnectionState.ready) {
    return {
      'ok': false,
      'error':
          server.error ??
          switch (server.state) {
            McpConnectionState.needsLogin => runtime.say(
              'The server asks to sign in.',
            ),
            McpConnectionState.needsConsent => runtime.say(
              'This server runs a program. Allow it in the app on the phone.',
            ),
            McpConnectionState.needsLinux => runtime.say(
              'This server needs Linux, which is installed in the app on the '
              'phone.',
            ),
            McpConnectionState.connecting => runtime.say(
              'The server is still starting. Try again in a moment.',
            ),
            _ => runtime.say('The server is not connected.'),
          },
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
