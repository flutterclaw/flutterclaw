import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import 'gateway_address.dart';
import 'network_failure.dart';
import 'request_abort.dart';
import 'transport.dart';
import 'websocket_upgrade.dart';

/// A request body that is produced while it is sent.
final class UploadBody {
  const UploadBody({
    required this.stream,
    required this.length,
    required this.contentType,
  });

  final Stream<List<int>> stream;
  final int length;
  final String contentType;
}

/// Sends requests to one server over the network.
///
/// It never follows a redirect, because the credentials in the request belong
/// to one address, and it keeps no cookies.
final class IoRequester implements HermesTransport {
  IoRequester(
    this.address, {
    required this.userAgent,
    HttpClient? client,
    this.timeout = const Duration(seconds: 30),
    this.maxBodyBytes = 64 * 1024 * 1024,
  }) : _client = client ?? HttpClient() {
    _client
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = null;
  }

  final GatewayAddress address;

  /// For example `FlutterClaw/2.0.0`.
  final String userAgent;

  /// For the complete answer of [send], and for every step of [open]: up to
  /// the headers, and between two pieces of a body.
  final Duration timeout;

  /// The largest answer [send] holds in memory.
  final int maxBodyBytes;
  final HttpClient _client;
  bool _isClosed = false;

  /// Where the last request came from. A connection that is given up while it
  /// opens ends with an error, and errors do not cross from one zone to another:
  /// [close] has to be in this one, or nobody could catch it.
  Zone _zone = Zone.current;

  /// Opens a socket with the proxies and certificates of the requests. See
  /// [upgradeToWebSocket].
  Future<MessageSocket> connect(Uri url, {List<String> protocols = const []}) {
    _zone = Zone.current;
    return upgradeToWebSocket(
      _client,
      url,
      protocols: protocols,
      headers: {HttpHeaders.userAgentHeader: userAgent},
    );
  }

  /// Throws a [HermesFailure] if no answer was received.
  @override
  Future<HttpReply> send(HttpCall call, {Duration? timeout}) async {
    final abort = RequestAbort();
    try {
      return await _exchange(call, abort).timeout(timeout ?? this.timeout);
    } on Object catch (error, stack) {
      abort.fire();
      throwNetworkFailure(error, stack);
    }
  }

  Future<HttpReply> _exchange(HttpCall call, RequestAbort abort) async {
    final request = await _open(call, abort);
    _write(request, call.body);
    final response = await request.close();
    final body = BytesBuilder(copy: false);
    await for (final part in response) {
      body.add(part);
      if (body.length > maxBodyBytes) {
        throw const HermesFailure(
          HermesFailureKind.protocolError,
          detail: 'The answer is too large',
        );
      }
    }
    return HttpReply(
      response.statusCode,
      headers: _headers(response),
      body: body.takeBytes(),
    );
  }

  @override
  Future<HttpReply> open(
    HttpCall call, {
    UploadBody? upload,
    CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final abort = RequestAbort();
    final detach = cancel?.onCancel((_) => abort.fire());
    try {
      final exchange = _begin(call, upload, abort);
      final response = await (cancel?.race(exchange) ?? exchange);
      return HttpReply(
        response.statusCode,
        headers: _headers(response),
        stream: _bodyOf(response, cancel),
      );
    } on Object catch (error, stack) {
      abort.fire();
      throwNetworkFailure(error, stack);
    } finally {
      detach?.call();
    }
  }

  /// Sends everything and waits for the headers of the answer.
  Future<HttpClientResponse> _begin(
    HttpCall call,
    UploadBody? upload,
    RequestAbort abort,
  ) async {
    final request = await _open(call, abort).timeout(timeout);
    if (upload == null) {
      _write(request, call.body);
    } else {
      request
        ..headers.set(HttpHeaders.contentTypeHeader, upload.contentType)
        ..contentLength = upload.length;
      await _send(upload.stream, request, abort);
    }
    final response = await request.close().timeout(timeout);
    if (abort.isFired) await response.listen(null).cancel();
    return response;
  }

  /// Gives up when the network has taken nothing for [timeout].
  Future<void> _send(
    Stream<List<int>> body,
    HttpClientRequest request,
    RequestAbort abort,
  ) async {
    var stall = Timer(timeout, abort.fire);
    try {
      await request.addStream(
        body.map((part) {
          stall.cancel();
          stall = Timer(timeout, abort.fire);
          return part;
        }),
      );
    } finally {
      stall.cancel();
    }
  }

  static void _write(HttpClientRequest request, Uint8List body) {
    if (body.isEmpty) return;
    request
      ..contentLength = body.length
      ..add(body);
  }

  /// Aborting a request has no effect once its answer has begun, so from then
  /// on [cancel] stops the reading, which closes the connection.
  Stream<List<int>> _bodyOf(
    HttpClientResponse response,
    CancelToken? cancel,
  ) async* {
    final parts = StreamIterator(response);
    try {
      while (true) {
        final next = parts.moveNext().timeout(timeout);
        if (!await (cancel?.race(next) ?? next)) return;
        yield parts.current;
      }
    } on Exception catch (error, stack) {
      throwNetworkFailure(error, stack);
    } finally {
      parts.cancel().ignore();
    }
  }

  Future<HttpClientRequest> _open(HttpCall call, RequestAbort abort) async {
    // Whoever still asks was too slow to notice, which is no mistake of theirs.
    if (_isClosed) {
      throw const HermesFailure(
        HermesFailureKind.connectionLost,
        detail: 'The client was closed',
      );
    }
    _zone = Zone.current;
    final request = await _client.openUrl(
      call.method,
      address.resolve(call.path, call.query),
    );
    abort.attach(request);
    request
      ..followRedirects = false
      ..headers.set(HttpHeaders.userAgentHeader, userAgent)
      ..headers.set(HttpHeaders.acceptHeader, 'application/json');
    call.headers.forEach(request.headers.set);
    return request;
  }

  static Map<String, String> _headers(HttpClientResponse response) {
    final headers = <String, String>{};
    response.headers.forEach((name, values) {
      headers[name] = values.join(', ');
    });
    return headers;
  }

  @override
  void close() {
    _isClosed = true;
    _zone.run(() => _client.close(force: true));
  }
}
