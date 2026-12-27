import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'gateway_socket.dart';
import 'guards.dart';
import 'module.dart';
import 'network.dart';
import 'request.dart';
import 'socket_wrapper.dart';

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

  /// Requested port; 0 picks a free one. See [boundPort].
  final int port;
  final List<GatewayModule> _modules;
  final HostRule hosts;
  final OriginRule origins;

  final _Gate _gate = _Gate();
  HttpServer? _server;
  Timer? _reaper;
  bool _closed = false;

  /// Ends the responses that are being streamed.
  final Set<void Function()> _streams = {};

  /// The port in use, or null while not listening.
  int? get boundPort => _gate.isBound ? _gate.port : null;

  /// Addresses in use.
  List<InternetAddress> get addresses => _gate.addresses;

  int get connectionCount => _gate.connectionCount;

  /// Makes the listener answer on exactly [wanted]. Existing connections of an
  /// address that is no longer wanted stay until they end by themselves.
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

  /// Stops listening. Requests in progress are cut off; WebSockets belong to
  /// their modules.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _reaper?.cancel();
    for (final end in [..._streams]) {
      end();
    }
    await _gate.unbindAll();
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
          if (_closed) {
            unawaited(socket.close(1001, 'gateway stopping'));
          } else {
            accept.onSocket(socket);
          }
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

    _streams.add(end);
    if (_closed) end();
    final incoming = socket.listen((_) {}, onError: end, onDone: end);
    // Paused by the socket when the client does not keep up.
    final outgoing = body
        .where((chunk) => chunk.isNotEmpty)
        .expand(
          (chunk) => isChunked ? [_chunkHead(chunk), chunk, _crlf] : [chunk],
        );
    try {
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
      _streams.remove(end);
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

/// Merges the sockets of several addresses into one server socket, and counts
/// who is connected.
final class _Gate extends StreamView<Socket> implements ServerSocket {
  factory _Gate() => _Gate._(StreamController(sync: true));

  _Gate._(this._accepted) : super(_accepted.stream);

  /// A desktop client opens some twenty at once when it starts.
  static const int _maxConnections = 96;
  static const int _maxPerAddress = 48;

  final StreamController<Socket> _accepted;
  final Map<String, ServerSocket> _bound = {};
  final Map<String, int> _connections = {};
  int connectionCount = 0;
  void Function()? onAccepted;

  bool get isBound => _bound.isNotEmpty;

  List<InternetAddress> get addresses => [
    for (final socket in _bound.values) socket.address,
  ];

  Future<Map<InternetAddress, SocketException>> bind(
    Iterable<InternetAddress> wanted,
    int port,
  ) async {
    final names = {for (final address in wanted) address.address};
    for (final gone in _bound.keys.toSet().difference(names)) {
      await _bound.remove(gone)?.close();
    }
    final failures = <InternetAddress, SocketException>{};
    for (final address in wanted) {
      if (_bound.containsKey(address.address)) continue;
      try {
        final socket = await ServerSocket.bind(
          address,
          // Every address gets the same port, also when the system chose it.
          _bound.isEmpty ? port : this.port,
          backlog: 16,
        );
        _bound[address.address] = socket;
        socket.listen(
          _onSocket,
          onError: (Object error) => _log.fine('accept failed: $error'),
          onDone: () {
            if (identical(_bound[address.address], socket)) {
              _bound.remove(address.address);
            }
          },
        );
      } on SocketException catch (error) {
        failures[address] = error;
      }
    }
    return failures;
  }

  Future<void> unbindAll() async {
    final sockets = [..._bound.values];
    _bound.clear();
    for (final socket in sockets) {
      await socket.close();
    }
  }

  void _onSocket(Socket socket) {
    final String from;
    try {
      from = plainAddress(socket.remoteAddress);
    } on SocketException {
      // Closed before we got to it.
      socket.destroy();
      return;
    }
    final held = _connections[from] ?? 0;
    if (connectionCount >= _maxConnections || held >= _maxPerAddress) {
      _log.warning('Too many connections, one was refused');
      socket.destroy();
      return;
    }
    connectionCount++;
    _connections[from] = held + 1;
    onAccepted?.call();
    _accepted.add(
      _CountedSocket(socket, () {
        connectionCount--;
        final left = (_connections[from] ?? 1) - 1;
        if (left <= 0) {
          _connections.remove(from);
        } else {
          _connections[from] = left;
        }
      }),
    );
  }

  @override
  InternetAddress get address => _bound.isEmpty
      ? InternetAddress.loopbackIPv4
      : _bound.values.first.address;

  @override
  int get port => _bound.isEmpty ? 0 : _bound.values.first.port;

  @override
  Future<ServerSocket> close() async {
    await unbindAll();
    return this;
  }
}

/// Tells when a connection is over. The `done` of a socket does not complete
/// when it is destroyed.
final class _CountedSocket extends SocketWrapper {
  _CountedSocket(super.inner, this._onOver) {
    unawaited(inner.done.then((_) => _over(), onError: (Object _) => _over()));
  }

  void Function()? _onOver;

  void _over() {
    final callback = _onOver;
    _onOver = null;
    callback?.call();
  }

  @override
  void destroy() {
    super.destroy();
    _over();
  }
}
