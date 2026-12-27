import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'gate.dart';
import 'gateway_socket.dart';
import 'guards.dart';
import 'module.dart';
import 'network.dart';
import 'request.dart';

final Logger _log = Logger('fc.gateway.http');

/// Serves a set of modules on one port, on the addresses it is told.
///
/// Limits come before everything else: how many connections an address may
/// hold, which names and web pages may be used, how large a request may be. No
/// timer runs while nobody is connected.
final class HttpListener {
  HttpListener({
    required this.name,
    required this.port,
    required List<GatewayModule> modules,
    required this.hosts,
    required this.origins,
  }) : _modules = List.unmodifiable(modules);

  /// For logs and the settings screen.
  final String name;

  /// Requested port; 0 picks a free one and stays with it. See [boundPort].
  final int port;
  final List<GatewayModule> _modules;

  /// May change at any time. Whoever is connected already stays.
  HostRule hosts;
  OriginRule origins;

  final Gate _gate = Gate();
  HttpServer? _server;
  Timer? _reaper;
  bool _closed = false;

  /// Open WebSockets, whether their clients have signed in or not.
  final Set<GatewaySocket> _sockets = {};

  /// The port in use, or null while not listening.
  int? get boundPort => _gate.isBound ? _gate.port : null;

  /// Addresses in use.
  List<InternetAddress> get addresses => _gate.addresses;

  int get connectionCount => _gate.connectionCount;

  /// Makes the listener answer on exactly [wanted]. Existing connections of an
  /// address that is no longer wanted stay; see [hangUp].
  ///
  /// Returns the addresses that could not be used, with the reason.
  Future<Map<InternetAddress, SocketException>> listenOn(
    Iterable<InternetAddress> wanted,
  ) async {
    if (_closed) throw StateError('$name was closed');
    if (_server == null) {
      final server = _server = HttpServer.listenOn(_gate)
        ..autoCompress = false
        ..idleTimeout = null;
      server.defaultResponseHeaders.clear();
      _gate.onAccepted = _armReaper;
      server.listen(
        (request) => unawaited(_serve(request)),
        onError: (Object error) => _log.fine('$name: $error'),
      );
    }
    return _gate.bind(wanted, port);
  }

  /// Whether the system still delivers connections. iOS closes the sockets of
  /// a suspended app without telling it.
  Future<bool> isAlive() async {
    for (final address in _gate.addresses) {
      try {
        final socket = await Socket.connect(
          address,
          _gate.port,
          timeout: const Duration(milliseconds: 500),
        );
        socket.destroy();
      } on SocketException {
        return false;
      }
    }
    return _gate.isBound;
  }

  /// Closes the sockets and opens them again on the same addresses.
  Future<Map<InternetAddress, SocketException>> rebind() async {
    final addresses = _gate.addresses;
    await _gate.unbindAll();
    return listenOn(addresses);
  }

  /// Ends the connections that came in through this port, or only those from
  /// other machines. WebSockets are closed with the code for a restart, which
  /// makes their clients come back; requests in progress are cut off.
  ///
  /// Completes when the clients have heard it, after two seconds at most.
  Future<void> hangUp({bool onlyRemote = false}) async {
    await Future.wait([
      for (final socket in [..._sockets])
        if (!onlyRemote || !socket.peer.isLoopback) _dismiss(socket),
    ]);
    _gate.cutOff(onlyRemote: onlyRemote);
  }

  /// What servers of both protocols say when they stop.
  static Future<void> _dismiss(GatewaySocket socket) =>
      socket.close(1012, 'service restart');

  /// Closes the port for good, and hangs up on everybody.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _reaper?.cancel();
    await _gate.unbindAll();
    await hangUp();
    await _server?.close(force: true);
  }

  /// Closes idle connections after a minute or two, with a timer that only
  /// exists while there are any.
  void _armReaper() {
    final server = _server;
    if (server == null || _closed) return;
    server.idleTimeout ??= const Duration(seconds: 60);
    _reaper?.cancel();
    _reaper = Timer(const Duration(seconds: 125), () {
      if (_closed) return;
      if (server.connectionsInfo().total == 0) {
        server.idleTimeout = null;
        _reaper = null;
      } else {
        _armReaper();
      }
    });
  }

  Future<void> _serve(HttpRequest raw) async {
    final watch = Stopwatch()..start();
    var status = 0;
    GatewayRequest? request;
    try {
      final info = raw.connectionInfo;
      if (info == null) return;
      final peer = Peer(
        address: plainAddress(info.remoteAddress),
        isLoopback: isLoopbackAddress(info.remoteAddress),
      );
      final refusal = _guard(raw);
      if (refusal != null) {
        status = refusal.status;
        return await _reply(raw, refusal);
      }
      request = _read(raw, peer);
      if (GatewaySocket.isUpgrade(raw)) {
        status = await _upgrade(raw, request);
        return;
      }
      final reply = await _dispatch(request);
      status = reply.status;
      await _reply(raw, reply, request);
    } on FormatException {
      status = 400;
      await _tryReply(raw, _error(400, 'Malformed request'), request);
    } on Object catch (error, stack) {
      if (error is HttpException || error is SocketException) {
        _log.fine('$name: connection lost: $error');
      } else {
        _log.severe('$name: request failed', redactSecrets('$error'), stack);
      }
      status = 500;
      await _tryReply(raw, _error(500, 'Internal error'), request);
    } finally {
      _armReaper();
      // Neither the query nor the headers: they carry credentials.
      _log.fine(
        () =>
            '$name: ${raw.method} ${raw.uri.path} $status '
            '${watch.elapsedMilliseconds} ms',
      );
    }
  }

  HttpReply? _guard(HttpRequest raw) {
    final host = raw.headers.value(HttpHeaders.hostHeader);
    if (!hosts.allows(host)) {
      return _error(
        400,
        'Invalid Host header. Use the address of this phone, or add the name '
        'to its allowed hosts.',
      );
    }
    if (!origins.allows(raw.headers.value('origin'), host: host)) {
      // A browser hides the body of a refused upgrade, and Hermes sends none.
      return GatewaySocket.isUpgrade(raw)
          ? HttpReply(403)
          : _error(403, 'Requests from other web sites are not allowed');
    }
    return null;
  }

  GatewayRequest _read(HttpRequest raw, Peer peer) {
    final headers = <String, String>{};
    raw.headers.forEach((name, values) => headers[name] = values.join(', '));
    return GatewayRequest(
      method: raw.method,
      uri: raw.uri.hasScheme
          ? Uri(path: raw.uri.path, query: raw.uri.query)
          : raw.uri,
      headers: headers,
      peer: peer,
      contentLength: _bodyLength(raw),
      body: raw,
    );
  }

  /// What the client announced; null for a body in chunks.
  static int? _bodyLength(HttpRequest raw) => switch (raw.contentLength) {
    final length when length >= 0 => length,
    _ => raw.headers.chunkedTransferEncoding ? null : 0,
  };

  Future<HttpReply> _dispatch(GatewayRequest request) async {
    try {
      for (final module in _modules) {
        final reply = await module.handle(request);
        if (reply != null) return reply;
      }
    } on BodyTooLarge {
      return _error(413, 'Request body too large');
    } on BodyInterrupted {
      return _error(408, 'The request was not completed in time');
    }
    return _error(404, 'Not found');
  }

  Future<int> _upgrade(HttpRequest raw, GatewayRequest request) async {
    if (!GatewaySocket.isWellFormed(raw)) {
      await _reply(raw, _error(400, 'Malformed WebSocket upgrade'));
      return 400;
    }
    for (final module in _modules) {
      switch (await module.upgrade(request)) {
        case null:
          continue;
        case RefuseUpgrade(:final reply):
          await _reply(raw, reply);
          return reply.status;
        case final AcceptUpgrade accept:
          final socket = await GatewaySocket.accept(
            raw,
            peer: request.peer,
            protocol: accept.protocol,
            maxMessageBytes: accept.maxMessageBytes,
            quotaBytes: accept.quotaBytes,
          );
          // The port may have been closed while the credential was checked.
          if (!_gate.isBound) {
            unawaited(_dismiss(socket));
            return 101;
          }
          _sockets.add(socket);
          unawaited(socket.done.then((_) => _sockets.remove(socket)));
          accept.onSocket(socket);
          return 101;
      }
    }
    await _reply(raw, _error(404, 'Not found'));
    return 404;
  }

  Future<void> _tryReply(
    HttpRequest raw,
    HttpReply reply,
    GatewayRequest? request,
  ) async {
    try {
      await _reply(raw, reply, request);
    } on Object {
      // The headers were on their way already, or the peer is gone.
      try {
        await raw.response.close();
      } on Object {
        // Nothing left to do.
      }
    }
  }

  Future<void> _reply(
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
    if (!(request?.isBodyRead ?? _bodyLength(raw) == 0)) {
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

  static HttpReply _error(int status, String detail) =>
      HttpReply.json({'detail': detail}, status: status);

  static const Map<String, String> _baseHeaders = {
    'cache-control': 'no-store',
    'content-security-policy': "default-src 'none'; frame-ancestors 'none'",
    'referrer-policy': 'no-referrer',
    'x-content-type-options': 'nosniff',
    'x-frame-options': 'DENY',
  };
}
