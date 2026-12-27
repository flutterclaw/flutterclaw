import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import 'io_requester.dart';

/// Requests to one server that can also stream, for large files.
///
/// [IoRequester] speaks over the network and [BufferedTransport] to a server
/// in memory.
abstract interface class HermesTransport implements HttpRequester {
  @override
  Future<HttpReply> send(HttpCall call, {Duration? timeout});

  /// The reply has its body in [HttpReply.stream], which arrives while it is
  /// read. [upload] replaces the body of [call].
  Future<HttpReply> open(
    HttpCall call, {
    UploadBody? upload,
    CancelToken? cancel,
  });
}

/// Gives any [HttpRequester] the streaming calls, by holding the content in
/// memory. Right for the server on this phone, where nothing is transferred.
final class BufferedTransport implements HermesTransport {
  BufferedTransport(this._inner);

  final HttpRequester _inner;

  @override
  Future<HttpReply> send(HttpCall call, {Duration? timeout}) {
    final reply = _inner.send(call);
    return timeout == null ? reply : reply.timeout(timeout);
  }

  @override
  Future<HttpReply> open(
    HttpCall call, {
    UploadBody? upload,
    CancelToken? cancel,
  }) async {
    var request = call;
    if (upload != null) {
      final body = BytesBuilder(copy: false);
      await upload.stream.forEach(body.add);
      request = HttpCall(
        call.method,
        call.path,
        query: call.query,
        headers: {...call.headers, 'content-type': upload.contentType},
        body: body.takeBytes(),
      );
    }
    final reply =
        await (cancel?.race(_inner.send(request)) ?? _inner.send(request));
    if (reply.stream != null) return reply;
    return HttpReply(
      reply.status,
      headers: reply.headers,
      stream: Stream.value(reply.body),
    );
  }

  @override
  void close() => _inner.close();
}
