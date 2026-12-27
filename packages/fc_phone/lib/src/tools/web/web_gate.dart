import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// The same words as the rest of the rules use.
// ignore: implementation_imports
import 'package:fc_runtime/src/tools/net/address_guard.dart'
    show localTargetMessage;
import 'package:logging/logging.dart';

import 'web_addresses.dart';

/// Connects to a server. Injected in tests.
typedef Connector = Future<Socket> Function(InternetAddress address, int port);

final Logger _log = Logger('fc.phone.web');

/// The proxy all pages load through.
///
/// A system browser resolves names by itself, so whoever owns a name could make
/// it stand for the router at home a moment after we looked. Here the address is
/// checked and connected to in one step, for everything a page loads: parts,
/// frames, redirects, scripts in the background and web sockets.
///
/// It listens on this phone only. Another app that finds it reaches what it
/// could reach without it.
final class WebGate {
  WebGate._(this._server, this._addresses, this._connector) {
    _server.listen(_serve, onError: (Object _) {});
  }

  static Future<WebGate> open(
    WebAddresses addresses, {
    Connector connector = _connectTo,
  }) async => WebGate._(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    addresses,
    connector,
  );

  static Future<Socket> _connectTo(InternetAddress address, int port) =>
      Socket.connect(address, port, timeout: _patience);

  static const int _maxHead = 64 * 1024;
  static const int _maxConnections = 256;
  static const Duration _patience = Duration(seconds: 15);

  final ServerSocket _server;
  final WebAddresses _addresses;
  final Connector _connector;
  final Set<Socket> _open = {};
  bool _isClosed = false;

  Uri get address =>
      Uri(scheme: 'http', host: _server.address.address, port: _server.port);

  Future<void> close() async {
    _isClosed = true;
    await _server.close();
    for (final socket in _open.toList()) {
      socket.destroy();
    }
  }

  Future<void> _serve(Socket client) async {
    if (_isClosed || _open.length >= _maxConnections) {
      client.destroy();
      return;
    }
    _keep(client);
    try {
      final (:head, :rest) = await _readHead(client).timeout(_patience);
      final request = _GateRequest.parse(head);
      if (request == null) {
        await _refuse(client, 400, 'Bad request');
        return;
      }
      final Socket server;
      try {
        server = await _connect(request.host, request.port);
      } on WebAddressRefused catch (error) {
        await _refuse(client, 403, error.message);
        return;
      } on SocketException {
        await _refuse(client, 502, 'The server cannot be reached.');
        return;
      } on TimeoutException {
        await _refuse(client, 504, 'The server does not answer.');
        return;
      }
      _keep(server);
      final Stream<List<int>> answer;
      if (request.forward case final head?) {
        server.add(head);
        answer = _lastAnswer(server);
      } else {
        client.add(ascii.encode('HTTP/1.1 200 Connection established\r\n\r\n'));
        answer = server;
      }
      await Future.wait([_pipe(rest, server), _pipe(answer, client)]);
    } on TimeoutException {
      // Whoever connects and says nothing gets nothing.
    } on _HeadTooLong {
      _log.fine('A request to the web gate was too long');
    } on SocketException {
      // One of the two sides is gone.
    } finally {
      client.destroy();
    }
  }

  void _keep(Socket socket) {
    _open.add(socket);
    socket.done.ignore();
    unawaited(
      socket.done.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        _open.remove(socket);
        socket.destroy();
      }),
    );
  }

  Future<Socket> _connect(String host, int port) async {
    final found = await _addresses.resolve(host, port).timeout(_patience);
    SocketException? failure;
    for (final address in found.take(4)) {
      try {
        final socket = await _connector(address, port);
        if (_addresses.isAllowedByUser(host, port) ||
            !isSameNetwork(socket.address, socket.remoteAddress)) {
          return socket;
        }
        socket.destroy();
        throw const WebAddressRefused(localTargetMessage);
      } on SocketException catch (error) {
        failure = error;
      }
    }
    throw failure!;
  }

  /// What [server] answers, told to the client as the end of the connection.
  ///
  /// The server was told as well, but one that keeps it open would get the next
  /// request, which may be for another site and have its cookies.
  static Stream<List<int>> _lastAnswer(Stream<Uint8List> server) async* {
    var from = server;
    bool isInterim;
    do {
      final (:head, :rest) = await _readHead(from);
      final lines = _linesOf(head);
      yield _headOf(lines.first, lines.skip(1));
      isInterim = lines.first.startsWith(RegExp(r'HTTP/1\.\d 1\d\d'));
      from = rest;
    } while (isInterim);
    yield* from;
  }

  /// Copies one direction and passes its end on.
  static Future<void> _pipe(Stream<List<int>> from, Socket to) async {
    try {
      await to.addStream(from);
      await to.close();
    } on SocketException {
      to.destroy();
    } on StateError {
      to.destroy();
    } on _HeadTooLong {
      to.destroy();
    }
  }

  static Future<void> _refuse(Socket client, int status, String why) async {
    final body = utf8.encode(why);
    client
      ..add(
        ascii.encode(
          'HTTP/1.1 $status Refused\r\n'
          'Content-Type: text/plain; charset=utf-8\r\n'
          'Content-Length: ${body.length}\r\n'
          'Connection: close\r\n\r\n',
        ),
      )
      ..add(body);
    await client.flush();
    await client.close();
  }

  /// Everything up to the empty line, and the bytes after it as they arrive.
  static Future<({String head, Stream<Uint8List> rest})> _readHead(
    Stream<Uint8List> from,
  ) {
    final result = Completer<({String head, Stream<Uint8List> rest})>();
    final bytes = BytesBuilder();
    late final StreamSubscription<Uint8List> subscription;
    subscription = from.listen(
      (chunk) {
        bytes.add(chunk);
        final all = bytes.toBytes();
        final end = _endOfHead(all);
        if (end < 0) {
          if (all.length > _maxHead) {
            unawaited(subscription.cancel());
            result.completeError(const _HeadTooLong());
          }
          return;
        }
        subscription.pause();
        final rest = StreamController<Uint8List>(
          onListen: subscription.resume,
          onPause: subscription.pause,
          onResume: subscription.resume,
          onCancel: subscription.cancel,
        );
        if (all.length > end) rest.add(Uint8List.sublistView(all, end));
        subscription
          ..onData(rest.add)
          ..onError(rest.addError)
          ..onDone(() => unawaited(rest.close()));
        result.complete((
          head: latin1.decode(Uint8List.sublistView(all, 0, end)),
          rest: rest.stream,
        ));
      },
      onError: (Object error) {
        if (!result.isCompleted) result.completeError(error);
      },
      onDone: () {
        if (!result.isCompleted) {
          result.completeError(const SocketException.closed());
        }
      },
    );
    return result.future;
  }

  /// Behind the first empty line. Some servers end lines without a return.
  static int _endOfHead(Uint8List bytes) {
    for (var i = 1; i < bytes.length; i++) {
      if (bytes[i] != 10) continue;
      final before = bytes[i - 1] == 13 ? i - 2 : i - 1;
      if (before >= 0 && bytes[before] == 10) return i + 1;
    }
    return -1;
  }
}

List<String> _linesOf(String head) => head.split(RegExp('\r?\n'));

/// The head of a message without what is only for the next hop, saying that the
/// connection ends with it: the next request may be for another server.
List<int> _headOf(String first, Iterable<String> headers) => latin1.encode(
  [
    first,
    for (final line in headers)
      if (line.isNotEmpty && !_forNextHop.hasMatch(line)) line,
    'Connection: close',
    '',
    '',
  ].join('\r\n'),
);

final RegExp _forNextHop = RegExp(
  r'^(proxy-[\w-]+|connection|keep-alive)\s*:',
  caseSensitive: false,
);

/// Whether [theirs] is this phone or a neighbor of it, going by [ours], the
/// address it was reached from.
///
/// Addresses of version 6 are public also at home. A page learns ours from its
/// visitor and could send the browser back to it, or to the printer next door.
bool isSameNetwork(InternetAddress ours, InternetAddress theirs) {
  final a = ours.rawAddress;
  final b = theirs.rawAddress;
  if (a.length != b.length) return false;
  // The first half of an address of version 6 names the network.
  final length = a.length == 16 ? 8 : a.length;
  for (var i = 0; i < length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

final class _HeadTooLong implements Exception {
  const _HeadTooLong();
}

final class _GateRequest {
  const _GateRequest(this.host, this.port, this.forward);

  final String host;
  final int port;

  /// The head to send on, or null when the client wants a tunnel.
  final List<int>? forward;

  static _GateRequest? parse(String head) {
    final lines = _linesOf(head);
    final words = lines.first.split(' ');
    if (words.length != 3 || !words[2].startsWith('HTTP/1.')) return null;
    if (words[0] == 'CONNECT') {
      final target = Uri.tryParse('https://${words[1]}');
      if (target == null || target.host.isEmpty || target.userInfo.isNotEmpty) {
        return null;
      }
      return _GateRequest(target.host, target.port, null);
    }
    final target = Uri.tryParse(words[1]);
    if (target == null || target.scheme != 'http' || target.host.isEmpty) {
      return null;
    }
    final path = target.path.isEmpty ? '/' : target.path;
    final query = target.hasQuery ? '?${target.query}' : '';
    return _GateRequest(
      target.host,
      target.port,
      _headOf('${words[0]} $path$query HTTP/1.1', lines.skip(1)),
    );
  }
}
