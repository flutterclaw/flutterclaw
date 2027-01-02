import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// The answer of a web service, whatever its status.
@immutable
final class ServiceReply {
  const ServiceReply(this.status, this.headers, this.bytes);

  final int status;

  /// Lowercase names.
  final Map<String, String> headers;
  final Uint8List bytes;

  bool get isOk => status >= 200 && status < 300;

  String get text => utf8.decode(bytes, allowMalformed: true);

  /// The body as a JSON object, or an empty one when it is something else.
  JsonMap get json => tryDecodeJsonObject(text) ?? const {};
}

/// No answer came.
final class ServiceUnreachable implements Exception {
  const ServiceUnreachable(
    this.reason, {
    required this.mayHaveArrived,
    this.isLasting = false,
  });

  /// Without addresses, which can contain a token.
  final String reason;

  /// False when the request certainly never left. True means that the service may
  /// have acted on it.
  final bool mayHaveArrived;

  /// Whether the same request would fail again a moment later.
  final bool isLasting;

  @override
  String toString() => 'ServiceUnreachable: $reason';
}

/// A file inside a multipart body.
@immutable
final class ServiceFile {
  const ServiceFile({
    required this.field,
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String field;
  final String name;
  final String mimeType;
  final Uint8List bytes;
}

/// HTTP for adapters: every request has a deadline and can be cancelled, and a
/// failure says whether the request may have had an effect.
final class ServiceClient {
  ServiceClient({HttpClient? client})
    : _client = client ?? HttpClient()
        ..connectionTimeout = const Duration(seconds: 10)
        ..idleTimeout = const Duration(seconds: 15);

  final HttpClient _client;

  /// For WebSockets of the same service.
  HttpClient get raw => _client;

  /// Sends a request and reads the whole answer, up to [maxBytes].
  ///
  /// At most one of [json], [form], [files] and [body] is used; [form] goes
  /// along with [files]. Throws [ServiceUnreachable] or [CancelledException].
  Future<ServiceReply> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    Object? json,
    Map<String, String>? form,
    List<ServiceFile>? files,
    Uint8List? body,
    Duration timeout = const Duration(seconds: 20),
    int maxBytes = 8 << 20,
    required CancelToken cancel,
  }) async {
    final (type, content) = _encode(json, form, files, body);
    final response = await _open(
      method,
      url,
      headers: {'content-type': ?type, ...headers},
      body: content,
      timeout: timeout,
      cancel: cancel,
    );
    final bytes = BytesBuilder(copy: false);
    try {
      await cancel.race(
        response
            .forEach((chunk) {
              if (bytes.length + chunk.length > maxBytes) {
                throw const HttpException('Answer too long');
              }
              bytes.add(chunk);
            })
            .timeout(timeout),
      );
    } on CancelledException {
      _abandon(response);
      rethrow;
    } on Exception catch (error) {
      _abandon(response);
      throw ServiceUnreachable(_reasonOf(error), mayHaveArrived: true);
    }
    return ServiceReply(
      response.statusCode,
      _headersOf(response),
      bytes.takeBytes(),
    );
  }

  /// Downloads a file as it arrives. Throws [ServiceUnreachable] when the answer
  /// is not a success or longer than [maxBytes].
  Stream<List<int>> download(
    Uri url, {
    Map<String, String> headers = const {},
    int maxBytes = 50 << 20,
    required CancelToken cancel,
  }) async* {
    final response = await _open(
      'GET',
      url,
      headers: headers,
      timeout: const Duration(seconds: 20),
      cancel: cancel,
    );
    if (response.statusCode != 200) {
      _abandon(response);
      throw ServiceUnreachable(
        'The file could not be downloaded (${response.statusCode})',
        mayHaveArrived: true,
        isLasting: response.statusCode < 500,
      );
    }
    var received = 0;
    final chunks = StreamIterator(response);
    try {
      while (await _next(chunks, cancel)) {
        received += chunks.current.length;
        if (received > maxBytes) {
          throw const ServiceUnreachable(
            'The file is too large',
            mayHaveArrived: true,
            isLasting: true,
          );
        }
        yield chunks.current;
      }
    } finally {
      // Closes the connection unless everything has been read.
      unawaited(chunks.cancel());
    }
  }

  static Future<bool> _next(
    StreamIterator<List<int>> chunks,
    CancelToken cancel,
  ) async {
    try {
      return await cancel.race(
        chunks.moveNext().timeout(const Duration(seconds: 30)),
      );
    } on CancelledException {
      rethrow;
    } on Exception catch (error) {
      throw ServiceUnreachable(_reasonOf(error), mayHaveArrived: true);
    }
  }

  void close() => _client.close(force: true);

  Future<HttpClientResponse> _open(
    String method,
    Uri url, {
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required CancelToken cancel,
  }) async {
    cancel.throwIfCancelled();
    final HttpClientRequest request;
    final Future<HttpClientRequest> opening;
    try {
      opening = _client.openUrl(method, url);
    } on ArgumentError {
      throw const ServiceUnreachable(
        'This address cannot be used',
        mayHaveArrived: false,
        isLasting: true,
      );
    }
    try {
      request = await cancel.race(opening.timeout(timeout));
    } on CancelledException {
      opening.then((late) => late.abort(), onError: (_) {}).ignore();
      rethrow;
    } on Exception catch (error) {
      opening.then((late) => late.abort(), onError: (_) {}).ignore();
      // Nothing was written yet.
      throw ServiceUnreachable(_reasonOf(error), mayHaveArrived: false);
    }
    request.followRedirects = false;
    try {
      headers.forEach(request.headers.set);
    } on FormatException {
      request.abort();
      throw const ServiceUnreachable(
        'The token holds characters that cannot be sent',
        mayHaveArrived: false,
        isLasting: true,
      );
    }
    try {
      if (body != null) {
        request
          ..contentLength = body.length
          ..add(body);
      }
      return await cancel.race(request.close().timeout(timeout));
    } on CancelledException {
      request.abort();
      rethrow;
    } on Exception catch (error) {
      request.abort();
      throw ServiceUnreachable(_reasonOf(error), mayHaveArrived: true);
    }
  }

  static void _abandon(HttpClientResponse response) => response
      .detachSocket()
      .then((socket) => socket.destroy(), onError: (_) {})
      .ignore();

  static Map<String, String> _headersOf(HttpClientResponse response) {
    final headers = <String, String>{};
    response.headers.forEach((name, values) {
      headers[name] = values.join(', ');
    });
    return headers;
  }

  static String _reasonOf(Exception error) => switch (error) {
    TimeoutException() => 'The service did not answer in time',
    SocketException(:final osError?) => osError.message,
    HandshakeException() || TlsException() => 'No secure connection',
    HttpException(:final message) => message,
    _ => 'The connection was lost',
  };

  static (String?, Uint8List?) _encode(
    Object? json,
    Map<String, String>? form,
    List<ServiceFile>? files,
    Uint8List? body,
  ) {
    if (json != null) {
      return ('application/json; charset=utf-8', utf8.encode(encodeJson(json)));
    }
    if (files == null) {
      if (form == null) return (null, body);
      final fields = [
        for (final MapEntry(:key, :value) in form.entries)
          '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value)}',
      ];
      return (
        'application/x-www-form-urlencoded',
        utf8.encode(fields.join('&')),
      );
    }
    final boundary = 'fc-${randomHex(12)}';
    final out = BytesBuilder(copy: false);
    void line(String text) => out.add(utf8.encode('$text\r\n'));
    // Quotes and line breaks in a name would end the header early.
    String clean(String name) => name.replaceAll(RegExp(r'["\r\n\\]'), '_');
    for (final MapEntry(:key, :value) in (form ?? const {}).entries) {
      line('--$boundary');
      line('content-disposition: form-data; name="${clean(key)}"');
      line('');
      line(value);
    }
    for (final file in files) {
      line('--$boundary');
      line(
        'content-disposition: form-data; name="${clean(file.field)}"; '
        'filename="${clean(file.name)}"',
      );
      line('content-type: ${clean(file.mimeType)}');
      line('');
      out.add(file.bytes);
      line('');
    }
    line('--$boundary--');
    return ('multipart/form-data; boundary=$boundary', out.takeBytes());
  }
}
