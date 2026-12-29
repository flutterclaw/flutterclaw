import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'gate.dart';
import 'gateway_socket.dart';
import 'guards.dart';
import 'module.dart';
import 'network.dart';
import 'reply_writer.dart';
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
    this._isUnderAnyName,
  }) : _modules = List.unmodifiable(modules);

  /// For logs and the settings screen.
  final String name;

  /// Requested port; 0 picks a free one and stays with it. See [boundPort].
  final int port;
  final List<GatewayModule> _modules;

  /// May change at any time. Whoever is connected already stays.
  HostRule hosts;
  OriginRule origins;

  /// Requests that [hosts] does not concern. Their answers must need a key, so
  /// that a page whose name was turned to the phone learns nothing from them.
  final bool Function(String method, String path)? _isUnderAnyName;

  final Gate _gate = Gate();
  late final ReplyWriter _replies = ReplyWriter(name);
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
      final visitor = _gate.visitor(info.remoteAddress, info.remotePort)
        ?..asked();
      final peer = Peer(
        address: plainAddress(info.remoteAddress),
        isLoopback: isLoopbackAddress(info.remoteAddress),
        isOnThisPhone: _gate.isOwn(info.remoteAddress),
        onSignedIn: visitor?.signedIn,
      );
      final refusal = _guard(raw);
      if (refusal != null) {
        status = refusal.status;
        return await _replies.write(raw, refusal);
      }
      request = _read(raw, peer);
      if (GatewaySocket.isUpgrade(raw)) {
        status = await _upgrade(raw, request);
        return;
      }
      final reply = await _dispatch(request);
      status = reply.status;
      if (request.isBodyRead) visitor?.answered();
      await _replies.write(raw, reply, request);
    } on FormatException {
      status = 400;
      await _replies.tryWrite(raw, _error(400, 'Malformed request'), request);
    } on Object catch (error, stack) {
      if (error is HttpException || error is SocketException) {
        _log.fine('$name: connection lost: $error');
      } else {
        _log.severe('$name: request failed', redactSecrets('$error'), stack);
      }
      status = 500;
      await _replies.tryWrite(raw, _error(500, 'Internal error'), request);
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
    final isUnderAnyName =
        _isUnderAnyName?.call(raw.method, raw.uri.path) ?? false;
    if (!isUnderAnyName && !hosts.allows(host)) {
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
      contentLength: ReplyWriter.bodyLength(raw),
      body: raw,
    );
  }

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
      await _replies.write(raw, _error(400, 'Malformed WebSocket upgrade'));
      return 400;
    }
    for (final module in _modules) {
      switch (await module.upgrade(request)) {
        case null:
          continue;
        case RefuseUpgrade(:final reply):
          await _replies.write(raw, reply);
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
    await _replies.write(raw, _error(404, 'Not found'));
    return 404;
  }

  static HttpReply _error(int status, String detail) =>
      HttpReply.json({'detail': detail}, status: status);
}
