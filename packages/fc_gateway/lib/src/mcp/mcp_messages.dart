import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// The words of the Model Context Protocol this server speaks, as plain data.

/// Versions without sessions: every request says which one it uses.
const List<String> modernVersions = ['2026-07-28'];

/// Versions that begin with `initialize`, newest first.
const List<String> handshakeVersions = [
  '2025-11-25', '2025-06-18', '2025-03-26', //
];

const int parseError = -32700;
const int invalidRequest = -32600;
const int methodNotFound = -32601;
const int invalidParams = -32602;
const int internalError = -32603;
const int headerMismatch = -32020;
const int unsupportedVersion = -32022;

/// A request that is answered with a JSON-RPC error.
final class McpRefusal implements Exception {
  const McpRefusal(this.code, this.message, {this.status = 200, this.data});

  final int code;
  final String message;

  /// The HTTP status of the answer.
  final int status;
  final JsonMap? data;

  @override
  String toString() => 'McpRefusal($code): $message';
}

JsonMap resultMessage(Object? id, JsonMap result) => {
  'jsonrpc': '2.0',
  'id': id,
  'result': result,
};

JsonMap errorMessage(Object? id, int code, String message, {JsonMap? data}) => {
  'jsonrpc': '2.0',
  'id': id,
  'error': {'code': code, 'message': message, 'data': ?data},
};

/// A header that may carry a value which is not plain ASCII.
String? decodeHeaderValue(String? value) {
  if (value == null ||
      !value.startsWith('=?base64?') ||
      !value.endsWith('?=')) {
    return value;
  }
  try {
    return utf8.decode(base64.decode(value.substring(9, value.length - 2)));
  } on FormatException {
    return value;
  }
}
