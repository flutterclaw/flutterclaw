import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'request.dart';

final Logger _log = Logger('fc.gateway.http');

/// Puts answers on the line, and gets out of the ways in which `dart:io` could
/// be kept waiting by a client.
final class ReplyWriter {
  const ReplyWriter(this.name);

  /// Of the listener, for logs.
  final String name;

  /// What the client announced; null for a body in chunks.
  static int? bodyLength(HttpRequest raw) => switch (raw.contentLength) {
    final length when length >= 0 => length,
    _ => raw.headers.chunkedTransferEncoding ? null : 0,
  };

  /// Like [write], for an answer the client may no longer be there to get.
  Future<void> tryWrite(
    HttpRequest raw,
    HttpReply reply,
    GatewayRequest? request,
  ) async {
    try {
      await write(raw, reply, request);
    } on Object {
      // The headers were on their way already, or the peer is gone.
      try {
        await raw.response.close();
      } on Object {
        // Nothing left to do.
      }
    }
  }

  /// Sends [reply] as the answer to [raw]. [request] tells whether anybody read
  /// what the client sent.
  Future<void> write(
    HttpRequest raw,
    HttpReply reply, [
    GatewayRequest? request,
  ]) async {
    final response = raw.response..statusCode = reply.status;
    _baseHeaders.forEach(response.headers.set);
    reply.headers.forEach(response.headers.set);
    final stream = reply.stream;
    if (stream != null && raw.method != 'HEAD') return _stream(raw, stream);
    if (stream == null) response.contentLength = reply.body.length;
    if (!(request?.isBodyRead ?? bodyLength(raw) == 0)) {
      return _hangUp(raw, reply.body);
    }
    if (raw.method != 'HEAD') response.add(reply.body);
    await response.close();
  }

  /// Answers a request whose body nobody wants. `dart:io` would first read all
  /// of it, however long, and the client could keep us waiting for ever.
  Future<void> _hangUp(HttpRequest raw, Uint8List body) async {
    raw.response.persistentConnection = false;
    // ignore: close_sinks, destroyed below.
    final socket = await raw.response.detachSocket();
    try {
      if (raw.method != 'HEAD') socket.add(body);
      await socket.flush();
      await socket.close();
      // Closing while bytes are still arriving resets the connection, and the
      // client would lose the answer. So let some more of them come.
      var patience = 1 << 20;
      await socket
          .timeout(
            const Duration(seconds: 1),
            onTimeout: (sink) => sink.close(),
          )
          .takeWhile((chunk) => (patience -= chunk.length) > 0)
          .drain<void>();
    } on SocketException {
      // It left. Its loss.
    } finally {
      socket.destroy();
    }
  }

  /// Sends [body] as it is produced, over the bare socket: `dart:io` holds the
  /// headers back until there is some content, and notices that a client left
  /// only when it writes the next time.
  Future<void> _stream(HttpRequest raw, Stream<List<int>> body) async {
    final isChunked =
        raw.response.headers.contentLength < 0 && raw.protocolVersion != '1.0';
    raw.response
      ..persistentConnection = false
      ..headers.chunkedTransferEncoding = isChunked;
    // ignore: close_sinks, destroyed below.
    final socket = await raw.response.detachSocket();
    final over = Completer<void>();
    void end([Object? _]) {
      if (!over.isCompleted) over.complete();
    }

    final incoming = socket.listen((_) {}, onError: end, onDone: end);
    // Paused by the socket when the client does not keep up.
    final outgoing = body
        .where((chunk) => chunk.isNotEmpty)
        .expand(
          (chunk) => isChunked ? [_chunkHead(chunk), chunk, _crlf] : [chunk],
        );
    try {
      if (raw.connectionInfo == null) {
        // We cut it off while the answer was prepared. `addStream` would not
        // even listen, and the source would wait for a reader for ever.
        await body.listen(null).cancel();
        return;
      }
      final sent = socket
          .addStream(outgoing)
          .then(
            (_) async {
              if (isChunked) socket.add(_lastChunk);
              await socket.flush();
              end();
            },
            onError: (Object error) {
              // Without the last chunk the client can tell that something is missing.
              _log.fine('$name: stream cut off: $error');
              end();
            },
          );
      await over.future;
      unawaited(sent.onError((_, _) {}));
    } finally {
      await incoming.cancel();
      socket.destroy();
    }
  }

  static List<int> _chunkHead(List<int> chunk) =>
      ascii.encode('${chunk.length.toRadixString(16)}\r\n');
  static const List<int> _crlf = [13, 10];
  static const List<int> _lastChunk = [48, 13, 10, 13, 10];

  static const Map<String, String> _baseHeaders = {
    'cache-control': 'no-store',
    'content-security-policy': "default-src 'none'; frame-ancestors 'none'",
    'referrer-policy': 'no-referrer',
    'x-content-type-options': 'nosniff',
    'x-frame-options': 'DENY',
  };
}
