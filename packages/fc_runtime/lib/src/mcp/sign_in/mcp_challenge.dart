import '../../tools/net/safe_http.dart';
import '../mcp_protocol.dart';

/// What a server says in `WWW-Authenticate` about the login it wants (RFC 6750
/// and RFC 9728).
final class McpChallenge {
  const McpChallenge({this.metadata, this.scope, this.error});

  /// Names are matched as a whole, because a description can hold text such as
  /// `scope=` too.
  factory McpChallenge.parse(String? header) {
    final parts = <String, String>{};
    for (final match in _parameter.allMatches(header ?? '')) {
      parts.putIfAbsent(
        match[1]!.toLowerCase(),
        () => match[2]?.replaceAllMapped(_escaped, (m) => m[1]!) ?? match[3]!,
      );
    }
    return McpChallenge(
      metadata: Uri.tryParse(parts['resource_metadata'] ?? ''),
      scope: _scope(parts['scope']),
      error: parts['error'],
    );
  }

  /// Where the server describes itself.
  final Uri? metadata;

  /// What access is needed, as names with spaces between them.
  final String? scope;
  final String? error;

  /// Whether the login is fine, but does not cover what was asked for.
  bool get isMissingScope => error == 'insufficient_scope';

  static final RegExp _parameter = RegExp(
    r'(?<![\w-])([\w-]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^\s,"]+))',
  );
  static final RegExp _escaped = RegExp(r'\\(.)');

  /// Only what can be the name of an access is passed on: the model and the
  /// user read it.
  static String? _scope(String? text) {
    final scope = text?.trim() ?? '';
    return scope.length <= 2000 &&
            RegExp(r'^[\x21\x23-\x5b\x5d-\x7e]+( +[\x21\x23-\x5b\x5d-\x7e]+)*$')
                .hasMatch(scope)
        ? scope
        : null;
  }
}

/// The names of access in both [a] and [b], each once.
String? joinedScopes(String? a, String? b) {
  final names = {
    for (final scope in [a, b])
      for (final name in (scope ?? '').split(' '))
        if (name.isNotEmpty) name,
  };
  return names.isEmpty ? null : names.join(' ');
}

/// What is wrong when a server wants another login than it got, or null when
/// that is not what [response] says.
McpLoginRequired? loginWantedBy(SafeHttpResponse response) {
  if (response.status != 401 && response.status != 403) return null;
  final challenge = McpChallenge.parse(response.header('www-authenticate'));
  return response.status == 401 || challenge.isMissingScope
      ? McpLoginRequired(
          scope: challenge.scope,
          isForMore: challenge.isMissingScope,
        )
      : null;
}
