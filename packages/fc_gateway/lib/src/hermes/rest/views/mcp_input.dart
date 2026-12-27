import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A server as a client describes it, in a request to add one or in the
/// `mcp_servers` form of Hermes.
final class McpInput {
  const McpInput._(this.name, this.url, {this.token, this.enabled});

  /// Throws `invalid_params` for anything the phone cannot do, such as a server
  /// that is started with a command.
  factory McpInput.read(String name, JsonMap values, Phrases say) {
    for (final MapEntry(:key, :value) in values.entries) {
      final isEmpty =
          value == null ||
          value == '' ||
          (value is List<Object?> && value.isEmpty) ||
          (value is Map<Object?, Object?> && value.isEmpty);
      if (isEmpty || _known.contains(key)) continue;
      throw _refused(
        key,
        key == 'command' || key == 'args' || key == 'env'
            ? say('This phone can only reach MCP servers over HTTP.')
            : say('The phone has no setting “{name}” for a server.', {
                'name': key,
              }),
      );
    }
    final url = Uri.tryParse(switch (values['url']) {
      final String text => text.trim(),
      _ => '',
    });
    if (url == null || !url.hasScheme || url.host.isEmpty) {
      throw _refused('url', say('A server needs the address it listens on.'));
    }
    final enabled = values['enabled'];
    if (enabled != null && enabled is! bool) {
      throw _refused('enabled', 'enabled must be true or false.');
    }
    return McpInput._(
      name,
      url,
      token: _token(values, say),
      enabled: enabled as bool?,
    );
  }

  static const Set<String> _known = {
    'name',
    'url',
    'enabled',
    'bearer_token',
    'headers',
    'auth',
    'profile',
    'transport',
  };

  final String name;
  final Uri url;

  /// Null keeps the token the server has.
  final String? token;
  final bool? enabled;

  static String? _token(JsonMap values, Phrases say) {
    final auth = values['auth'];
    if (auth != null && auth != '' && auth != 'header' && auth != 'none') {
      throw _refused('auth', say('Sign in to this server on the phone.'));
    }
    if (values['bearer_token'] case final String token when token.isNotEmpty) {
      return token;
    }
    final headers = asJsonMap(values['headers']) ?? const {};
    if (headers.isEmpty) return null;
    final bearer = switch (headers.entries.singleOrNull) {
      MapEntry(:final key, value: final String value)
          when key.toLowerCase() == 'authorization' &&
              value.startsWith('Bearer ') =>
        value.substring(7).trim(),
      _ => null,
    };
    return bearer ??
        (throw _refused(
          'headers',
          say('Only a bearer token can be sent to a server.'),
        ));
  }
}

RuntimeRefusal _refused(String key, String detail) => RuntimeRefusal(
  RefusalReason.invalidParams,
  field: key,
  fields: [key],
  detail: detail,
);

/// [server] with another setting; its token stays.
McpServer serverWith(McpServer server, {required bool enabled}) => McpServer(
  name: server.name,
  url: server.url,
  isEnabled: enabled,
  agentIds: server.agentIds,
);
