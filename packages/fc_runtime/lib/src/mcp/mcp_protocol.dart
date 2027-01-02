import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// Versions without sessions, newest first: every request carries its version.
const List<String> modernVersions = ['2026-07-28'];

/// Versions that begin with an `initialize` handshake, newest first.
const List<String> handshakeVersions = [
  '2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05', //
];

const int unsupportedVersionCode = -32022;

/// A failure while talking to a server, with a sentence for the model and the
/// user.
sealed class McpException implements Exception {
  const McpException(this.message, {this.wasExecuted = true});

  final String message;

  /// False when the server cannot have done anything.
  final bool wasExecuted;

  /// Whether the request was sent and no answer to it came that says more. What
  /// the server did with it is not known then.
  bool get isUnknown => false;

  /// Whether the server has worded a part of [message].
  bool get quotesServer => false;

  /// The same without the [secrets] that a server may have repeated.
  McpException without(List<String> secrets) {
    final text = withoutSecrets(message, secrets);
    return text == message ? this : _with(message: text);
  }

  static String withoutSecrets(String text, List<String> secrets) {
    for (final secret in secrets) {
      for (final spelling in {secret, decodedPart(secret) ?? secret}) {
        // Something shorter is a part of ordinary words.
        if (spelling.length >= 4) text = text.replaceAll(spelling, '***');
      }
    }
    return text;
  }

  /// The same for a request that the server did or did not get, whatever went
  /// wrong afterwards or on the way to it. What the server said was not about
  /// this request then, so it proves nothing about the others.
  McpException forRequest({required bool wasSent}) =>
      _with(wasExecuted: wasSent);

  McpException _with({String? message, bool? wasExecuted});

  @override
  String toString() => 'McpException: $message';
}

/// The server answered a request with a JSON-RPC error. The connection is fine.
///
/// Whether something has happened all the same is only known to the server, so
/// its word for it does not count. Its message is text of others.
final class McpServerError extends McpException {
  McpServerError(this.code, String message, {this.data = const {}})
    : super('The server refused the request: $message ($code)');

  McpServerError._(
    this.code,
    super.message,
    this.data, {
    required super.wasExecuted,
  });

  @override
  McpException _with({String? message, bool? wasExecuted}) => McpServerError._(
    code,
    message ?? this.message,
    data,
    wasExecuted: wasExecuted ?? this.wasExecuted,
  );

  final int code;
  final JsonMap data;

  @override
  bool get quotesServer => true;

  /// Protocol versions the server named when it refused ours.
  List<String> get supportedVersions => data.strings('supported');
}

/// The server wants a valid token.
final class McpLoginRequired extends McpException {
  const McpLoginRequired({this.scope, this.isForMore = false, String? shownScope})
    : shownScope = shownScope ?? scope,
      super(
        'The server wants the user to sign in. In a chat with them, mcp_manage '
        'with connect and its name shows them a button for that. They can also '
        'do it in the app, under Connectors.',
        wasExecuted: false,
      );

  /// The access that the login must cover, when the one there is does not.
  final String? scope;

  /// What of [scope] people and models may see.
  final String? shownScope;

  /// Whether the login is fine for other calls.
  final bool isForMore;

  @override
  McpException without(List<String> secrets) => switch (shownScope) {
    final shown? => McpLoginRequired(
      scope: scope,
      isForMore: isForMore,
      shownScope: McpException.withoutSecrets(shown, secrets),
    ),
    null => this,
  };

  @override
  McpException _with({String? message, bool? wasExecuted}) =>
      McpLoginRequired(scope: scope, shownScope: shownScope);
}

/// The login is fine, but it does not cover this call.
final class McpAccessMissing extends McpException {
  const McpAccessMissing(super.message, {required this.quotesServer})
    : super(wasExecuted: false);

  @override
  final bool quotesServer;

  @override
  McpException _with({String? message, bool? wasExecuted}) =>
      McpAccessMissing(message ?? this.message, quotesServer: quotesServer);
}

/// The server does not speak the protocol, or broke off.
final class McpTransportError extends McpException {
  const McpTransportError(
    super.message, {
    this.status,
    super.wasExecuted,
    this.quotesServer = false,
  });

  /// The HTTP status of the answer that caused it. Null when there was none to
  /// this request.
  final int? status;

  /// Whether the service itself said no to this one request. It can be reached
  /// then, and its other tools may work. A wrong address (404, 405) and a page
  /// of whatever is in front of it are no such answer.
  bool get isRefusal => switch (status) {
    404 || 405 => false,
    429 => true,
    final status? => status >= 400 && status < 500 && quotesServer,
    null => false,
  };

  @override
  final bool quotesServer;

  @override
  bool get isUnknown => wasExecuted;

  @override
  McpException _with({String? message, bool? wasExecuted}) => McpTransportError(
    message ?? this.message,
    status: wasExecuted == null ? status : null,
    wasExecuted: wasExecuted ?? this.wasExecuted,
    quotesServer: quotesServer,
  );
}

/// The server no longer knows the session. The request was not handled.
final class McpSessionExpired extends McpException {
  const McpSessionExpired()
    : super('The session has expired.', wasExecuted: false);

  @override
  McpException _with({String? message, bool? wasExecuted}) => this;
}

/// What was agreed on with a server.
sealed class McpEra {
  const McpEra(this.version, {this.hasResources = false});

  final String version;

  /// Whether the server said that it has files or documents to read.
  final bool hasResources;
}

final class ModernEra extends McpEra {
  const ModernEra(super.version, {super.hasResources});
}

final class HandshakeEra extends McpEra {
  const HandshakeEra(super.version, {this.sessionId, super.hasResources});

  /// Null when the server keeps no sessions.
  final String? sessionId;
}

/// A server from before Streamable HTTP, with one event stream. Others of that
/// version answer plain requests, and count as [HandshakeEra].
final class StreamEra extends McpEra {
  const StreamEra() : super('2024-11-05');
}

/// What this app calls itself in front of servers.
JsonMap clientInfoOf(String appVersion) => {
  'name': 'FlutterClaw',
  'version': appVersion,
};

/// The `_meta` of a request, or null when it needs none. Servers of the modern
/// era want to know with every request who asks.
JsonMap? requestMeta(McpEra? era, JsonMap clientInfo, {int? progressToken}) =>
    era is! ModernEra && progressToken == null
    ? null
    : {
        if (era is ModernEra) ...{
          'io.modelcontextprotocol/protocolVersion': era.version,
          'io.modelcontextprotocol/clientInfo': clientInfo,
          'io.modelcontextprotocol/clientCapabilities':
              const <String, Object?>{},
        },
        'progressToken': ?progressToken,
      };

/// The result in the answer [message], which came with the HTTP [status]. An
/// error in it is thrown.
JsonMap resultOfAnswer(JsonMap message, {int? status}) {
  final error = message.object('error');
  if (error != null) {
    throw McpServerError(
      error.integer('code') ?? 0,
      error.str('message') ?? 'unknown error',
      data: error.object('data') ?? const {},
    );
  }
  final result = message.object('result');
  if (result == null) {
    throw McpTransportError(
      'The server sent an invalid answer.',
      status: status,
    );
  }
  if (result.str('resultType') == 'input_required') {
    throw const McpTransportError(
      'The server asks for more input in a way this app does not support.',
      wasExecuted: false,
    );
  }
  return result;
}

/// A version of the protocol that a server named and this app does not know.
McpTransportError unknownVersion(String version) {
  // Only a version is repeated: the model takes this sentence for ours.
  final name = RegExp(r'^[0-9.-]{1,20}$').hasMatch(version)
      ? 'version $version of the protocol'
      : 'a version of the protocol';
  return McpTransportError(
    'The server speaks $name that this app does not know.',
    wasExecuted: false,
  );
}

/// Makes [value] fit into an HTTP header, encoding what would not survive.
String encodeHeaderValue(String value) {
  final isPlain =
      RegExp(r'^[\x20-\x7e]*$').hasMatch(value) &&
      value == value.trim() &&
      !(value.startsWith('=?base64?') && value.endsWith('?='));
  return isPlain ? value : '=?base64?${base64.encode(utf8.encode(value))}?=';
}

/// The arguments a tool wants repeated in headers: path of property names to
/// the name behind `Mcp-Param-`. Null when the annotations are invalid, in
/// which case the tool must not be used.
Map<List<String>, String>? headerParameters(JsonMap schema) {
  final found = <List<String>, String>{};
  final names = <String>{};
  bool visit(JsonMap node, List<String> path, int depth) {
    if (depth > 16) return true;
    for (final MapEntry(:key, :value)
        in (node.object('properties') ?? const <String, Object?>{}).entries) {
      final property = asJsonMap(value);
      if (property == null) continue;
      final here = [...path, key];
      final header = property['x-mcp-header'];
      if (header != null) {
        if (header is! String ||
            !_token.hasMatch(header) ||
            !const {
              'string', 'integer', 'boolean', //
            }.contains(property['type']) ||
            !names.add(header.toLowerCase())) {
          return false;
        }
        found[here] = header;
      }
      if (!visit(property, here, depth + 1)) return false;
    }
    return true;
  }

  return visit(schema, const [], 0) ? found : null;
}

final RegExp _token = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

/// The `Mcp-Param-` headers for a call with [arguments].
Map<String, String> parameterHeaders(JsonMap schema, JsonMap arguments) {
  final headers = <String, String>{};
  (headerParameters(schema) ?? const {}).forEach((path, name) {
    Object? value = arguments;
    for (final key in path) {
      value = asJsonMap(value)?[key];
    }
    if (value is String || value is int || value is bool) {
      headers['Mcp-Param-$name'] = encodeHeaderValue('$value');
    }
  });
  return headers;
}
