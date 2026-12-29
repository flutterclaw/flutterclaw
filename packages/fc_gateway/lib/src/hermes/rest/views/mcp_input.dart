import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'mcp_view.dart';

/// A server as a client describes it, in a request to add one or in the
/// `mcp_servers` form of Hermes.
final class McpInput {
  const McpInput._(this.server, {this.token, this.headers = const {}});

  /// Throws `invalid_params` for anything the phone cannot do.
  ///
  /// A server that is started by a command runs a program on the phone, so no
  /// client adds or changes one. The one that is there, given as [known], can be
  /// part of a list that is sent back.
  factory McpInput.read(
    String name,
    JsonMap values,
    Phrases say, {
    McpServer? known,
  }) {
    if (values.text('command') != null) {
      final isUnchanged =
          known?.program != null &&
          mcpProgramRow(known!.program).entries.every(
            (entry) =>
                canonicalJson(values[entry.key] ?? entry.value) ==
                canonicalJson(entry.value),
          );
      if (!isUnchanged) {
        throw _refused(
          'command',
          say(
            'A server that is started by a command runs on the phone. Add or '
            'change it in the app there.',
          ),
        );
      }
      return McpInput._(known.copyWith(isEnabled: _enabled(values) ?? true));
    }
    for (final MapEntry(:key, :value) in values.entries) {
      final isEmpty =
          value == null ||
          value == '' ||
          (value is List<Object?> && value.isEmpty) ||
          (value is Map<Object?, Object?> && value.isEmpty);
      if (isEmpty || _known.contains(key)) continue;
      throw _refused(
        key,
        say('The phone has no setting “{name}” for a server.', {'name': key}),
      );
    }
    final url = Uri.tryParse(switch (values['url']) {
      final String text => text.trim(),
      _ => '',
    });
    if (url == null || !url.hasScheme || url.host.isEmpty) {
      throw _refused('url', say('A server needs the address it listens on.'));
    }
    return McpInput._(
      McpServer(
        name: name,
        url: url,
        title: known?.title,
        isEnabled: _enabled(values) ?? true,
        agentIds: known?.agentIds,
      ),
      token: _token(values, say),
      headers: _headers(values),
    );
  }

  static bool? _enabled(JsonMap values) {
    final enabled = values['enabled'];
    if (enabled != null && enabled is! bool) {
      throw _refused('enabled', 'enabled must be true or false.');
    }
    return enabled as bool?;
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

  final McpServer server;

  /// Null keeps the token the server has.
  final String? token;

  /// Values for other headers. Those it has already stay.
  final Map<String, String> headers;

  static String? _token(JsonMap values, Phrases say) {
    final auth = values['auth'];
    if (auth != null && auth != '' && auth != 'header' && auth != 'none') {
      throw _refused('auth', say('Sign in to this server on the phone.'));
    }
    if (values['bearer_token'] case final String token when token.isNotEmpty) {
      return token;
    }
    return values['bearer_token'] is String
        ? null
        : _bearerIn(asJsonMap(values['headers']) ?? const {});
  }

  static String? _bearerIn(JsonMap headers) => headers.entries
      .where((header) => header.key.toLowerCase() == 'authorization')
      .map((header) => _bearer.firstMatch('${header.value}')?[1])
      .firstOrNull;

  /// All but the token.
  static Map<String, String> _headers(JsonMap values) {
    final headers = asJsonMap(values['headers']) ?? const {};
    return {
      for (final MapEntry(:key, :value) in headers.entries)
        if (key.toLowerCase() != 'authorization' || !_bearer.hasMatch('$value'))
          key: '$value',
    };
  }

  static final RegExp _bearer = RegExp(
    r'^\s*bearer\s+(\S+)\s*$',
    caseSensitive: false,
  );
}

RuntimeRefusal _refused(String key, String detail) => RuntimeRefusal(
  RefusalReason.invalidParams,
  field: key,
  fields: [key],
  detail: detail,
);
