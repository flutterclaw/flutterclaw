import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../json.dart';

/// An HTTP request described as data, so the same client code can talk to a
/// remote gateway over the network and to the one on this phone in memory.
final class HttpCall {
  HttpCall(
    String method,
    this.path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    Uint8List? body,
  }) : method = method.toUpperCase(),
       query = query ?? const {},
       headers = {
         for (final e in (headers ?? const <String, String>{}).entries)
           e.key.toLowerCase(): e.value,
       },
       body = body ?? Uint8List(0);

  factory HttpCall.json(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Map<String, String>? headers,
  }) => HttpCall(
    method,
    path,
    query: query,
    headers: {'content-type': 'application/json', ...?headers},
    body: utf8.encode(encodeJson(body ?? const <String, Object?>{})),
  );

  final String method;

  /// Absolute path without the query, for example `/api/status`.
  final String path;
  final Map<String, String> query;

  /// Header names are lowercase.
  final Map<String, String> headers;
  final Uint8List body;

  /// The body as a JSON object, or null if it is something else.
  JsonMap? get jsonBody =>
      tryDecodeJsonObject(utf8.decode(body, allowMalformed: true));
}

/// The response to an [HttpCall].
final class HttpReply {
  HttpReply(
    this.status, {
    Map<String, String>? headers,
    Uint8List? body,
    this.stream,
  }) : headers = {
         for (final e in (headers ?? const <String, String>{}).entries)
           e.key.toLowerCase(): e.value,
       },
       body = body ?? Uint8List(0);

  factory HttpReply.json(
    Object? body, {
    int status = 200,
    Map<String, String>? headers,
  }) => HttpReply(
    status,
    headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
    body: utf8.encode(encodeJson(body)),
  );

  factory HttpReply.text(
    String body, {
    int status = 200,
    String contentType = 'text/plain; charset=utf-8',
    Map<String, String>? headers,
  }) => HttpReply(
    status,
    headers: {'content-type': contentType, ...?headers},
    body: utf8.encode(body),
  );

  /// A streamed response, such as server-sent events. [body] is then empty.
  factory HttpReply.streaming(
    Stream<List<int>> stream, {
    int status = 200,
    required String contentType,
    Map<String, String>? headers,
  }) => HttpReply(
    status,
    headers: {'content-type': contentType, ...?headers},
    stream: stream,
  );

  final int status;

  /// Header names are lowercase.
  final Map<String, String> headers;
  final Uint8List body;
  final Stream<List<int>>? stream;

  bool get isOk => status >= 200 && status < 300;

  String get text => utf8.decode(body, allowMalformed: true);

  /// The body as JSON, or null if it is not JSON.
  Object? get json {
    if (body.isEmpty) return null;
    try {
      return decodeJson(text);
    } on FormatException {
      return null;
    }
  }

  JsonMap? get jsonObject => asJsonMap(json);
}

/// Sends [HttpCall]s to one server.
abstract interface class HttpRequester {
  /// Completes with the reply whatever its status. Throws only when no reply
  /// was received.
  Future<HttpReply> send(HttpCall call);

  void close();
}
