import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../auth/server_probe.dart';
import '../connection/failure.dart';
import '../http/transport.dart';
import '../unsupported.dart';

/// The server understood a request and refused it.
final class HermesApiError implements Exception {
  const HermesApiError(this.status, this.message, {this.reason, this.body});

  factory HermesApiError.fromReply(HttpReply reply) {
    final json = reply.jsonObject;
    final detail = json?['detail'];
    final fields = detail is Map ? asJsonMap(detail) : json;
    return HermesApiError(
      reply.status,
      switch (detail) {
        final String text => text,
        // Validation errors are a list with one entry per field.
        [final Map<Object?, Object?> first, ...] =>
          asJsonMap(first)?.text('msg') ?? 'Invalid request',
        _ =>
          fields?.text('message') ??
              fields?.text('error') ??
              'The server answered ${reply.status}',
      },
      reason: detail is String && _code.hasMatch(detail)
          ? detail
          : fields?.text('reason') ?? fields?.text('error'),
      body: json,
    );
  }

  static final RegExp _code = RegExp(r'^[a-z][a-z0-9_]+$');

  final int status;

  /// Written by the server, in English.
  final String message;

  /// A machine-readable code such as `revision_conflict`, if there is one.
  final String? reason;
  final JsonMap? body;

  bool get isNotFound => status == 404;

  @override
  String toString() => 'HermesApiError($status, ${reason ?? message})';
}

/// Turns replies into JSON or into errors that say what is wrong.
final class ApiClient {
  ApiClient(this.transport);

  final HermesTransport transport;

  /// The answer as JSON of any shape.
  ///
  /// Throws [HermesApiError] for a refusal, [HermesUnsupported] if the server
  /// does not know the endpoint, and [HermesFailure] without a usable answer.
  Future<Object?> json(
    String method,
    String path, {
    Map<String, Object?> query = const {},
    Map<String, String> headers = const {},
    JsonMap? body,
    Duration? timeout,
  }) async {
    final call = body == null
        ? HttpCall(method, path, query: queryOf(query), headers: headers)
        : HttpCall.json(
            method,
            path,
            query: queryOf(query),
            headers: headers,
            body: body,
          );
    final reply = await transport.send(call, timeout: timeout);
    check(reply, path);
    final json = reply.json;
    if (json == null && !_isEmpty(reply)) {
      // The page of a Wi-Fi login, for example. The server has not seen the
      // request then, so this must not count as done.
      throw HermesServerProbe.failureOf(reply) ?? _unexpected;
    }
    return json;
  }

  static bool _isEmpty(HttpReply reply) {
    final text = reply.text.trim();
    return text.isEmpty || text == 'null';
  }

  Future<JsonMap> object(
    String method,
    String path, {
    Map<String, Object?> query = const {},
    Map<String, String> headers = const {},
    JsonMap? body,
    Duration? timeout,
  }) async =>
      asJsonMap(
        await json(
          method,
          path,
          query: query,
          headers: headers,
          body: body,
          timeout: timeout,
        ),
      ) ??
      (throw _unexpected);

  /// A list that is the whole answer, or in the field [key] of it.
  Future<List<JsonMap>> list(
    String path, {
    String? key,
    Map<String, Object?> query = const {},
  }) async {
    final answer = await json('GET', path, query: query);
    final items = answer is Map && key != null ? answer[key] : answer;
    if (items is! List) throw _unexpected;
    return [
      for (final item in items)
        if (asJsonMap(item) case final JsonMap object) object,
    ];
  }

  /// Reads the body of a reply that came from [HermesTransport.open].
  ///
  /// Throws a [HermesFailure] beyond [limit] bytes.
  static Future<HttpReply> collect(
    HttpReply reply, {
    int limit = 1024 * 1024,
  }) async {
    final stream = reply.stream;
    if (stream == null) return reply;
    final body = BytesBuilder(copy: false);
    await for (final part in stream) {
      body.add(part);
      if (body.length > limit) throw _unexpected;
    }
    return HttpReply(
      reply.status,
      headers: reply.headers,
      body: body.takeBytes(),
    );
  }

  static void check(HttpReply reply, String path) {
    if (reply.isOk) return;
    if (reply.status == 404) {
      final detail = reply.jsonObject?.str('detail') ?? '';
      if (detail.startsWith('No such API endpoint')) {
        throw HermesUnsupported(path);
      }
    }
    // A refusal in JSON comes from Hermes itself, even with status 503.
    if (reply.jsonObject == null) {
      throw HermesServerProbe.failureOf(reply) ??
          HermesApiError.fromReply(reply);
    }
    throw HermesApiError.fromReply(reply);
  }

  /// Leaves out what is null and writes the rest as text.
  static Map<String, String> queryOf(Map<String, Object?> query) => {
    for (final MapEntry(:key, :value) in query.entries)
      if (value != null) key: '$value',
  };

  static const HermesFailure _unexpected = HermesFailure(
    HermesFailureKind.protocolError,
    detail: 'The answer has an unexpected form',
  );
}
