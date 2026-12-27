import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

/// A request as it arrived.
final class Seen {
  Seen(this.method, this.uri, this.headers, this.body, this.clientPort);

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String body;

  /// The same for requests that share a connection.
  final int clientPort;

  JsonMap get json => tryDecodeJsonObject(body)!;
  Map<String, String> get form => Uri.splitQueryString(body);
}

/// An answer to play.
final class Reply {
  const Reply({
    this.status = 200,
    this.headers = const {},
    this.chunks = const [],
    this.end = ReplyEnd.close,
  });

  factory Reply.json(
    Object? json, {
    int status = 200,
    Map<String, String> headers = const {},
  }) => Reply(
    status: status,
    headers: {'content-type': 'application/json', ...headers},
    chunks: [utf8.encode(jsonEncode(json))],
  );

  /// Server-sent events; [chunk] splits the bytes into pieces of that size.
  factory Reply.sse(String body, {int? chunk, ReplyEnd end = ReplyEnd.close}) =>
      Reply(
        headers: const {'content-type': 'text/event-stream; charset=utf-8'},
        chunks: split(utf8.encode(body), chunk),
        end: end,
      );

  factory Reply.redirect(Uri to, {int status = 307}) =>
      Reply(status: status, headers: {'location': '$to'});

  /// Accepts the request and says nothing.
  static const Reply silence = Reply(end: ReplyEnd.neverStart);

  final int status;
  final Map<String, String> headers;
  final List<List<int>> chunks;
  final ReplyEnd end;
}

enum ReplyEnd {
  close,

  /// Leaves the connection open after the last chunk.
  hang,

  /// Drops the connection after the last chunk.
  drop,
  neverStart,
}

List<List<int>> split(List<int> bytes, int? size) => size == null
    ? [bytes]
    : [
        for (var i = 0; i < bytes.length; i += size)
          bytes.sublist(i, i + size < bytes.length ? i + size : bytes.length),
      ];

/// Plays provider answers on this machine.
final class FakeServer {
  FakeServer._(this._server) {
    _server.listen((request) => unawaited(_handle(request)));
  }

  static Future<FakeServer> start() async =>
      FakeServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final List<Seen> seen = [];

  /// Played in order; [fallback] afterwards.
  final List<Reply> replies = [];
  FutureOr<Reply> Function(Seen request) fallback = (_) =>
      Reply.json(const {'error': 'nothing scripted'}, status: 500);

  /// Completes when a client drops a connection that was left open.
  final Completer<void> clientGone = Completer();
  final StreamController<Seen> _arrivals = StreamController.broadcast();

  Stream<Seen> get arrivals => _arrivals.stream;

  int get port => _server.port;
  Uri get url => Uri.parse('http://127.0.0.1:$port/v1');
  String get origin => 'http://127.0.0.1:$port';
  String get host => '127.0.0.1:$port';

  Future<void> _handle(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    final entry = Seen(
      request.method,
      request.uri,
      headers,
      await utf8.decodeStream(request),
      request.connectionInfo!.remotePort,
    );
    seen.add(entry);
    _arrivals.add(entry);
    final reply = replies.isEmpty ? await fallback(entry) : replies.removeAt(0);
    final response = request.response
      ..statusCode = reply.status
      ..bufferOutput = false;
    reply.headers.forEach(response.headers.set);
    if (reply.end == ReplyEnd.close) {
      reply.chunks.forEach(response.add);
      await response.close();
      return;
    }
    // Without a length the client cannot know that more is missing.
    if (reply.end != ReplyEnd.neverStart) response.contentLength = 1 << 20;
    final socket = await response.detachSocket(
      writeHeaders: reply.end != ReplyEnd.neverStart,
    );
    reply.chunks.forEach(socket.add);
    await socket.flush();
    if (reply.end == ReplyEnd.drop) {
      socket.destroy();
      return;
    }
    void gone() {
      if (!clientGone.isCompleted) clientGone.complete();
      socket.destroy();
    }

    socket.listen(null, onDone: gone, onError: (Object _) => gone());
  }

  Future<void> close() async {
    await _arrivals.close();
    await _server.close(force: true);
  }
}
