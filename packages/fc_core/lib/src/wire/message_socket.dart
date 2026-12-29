import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'keep_alive.dart';
import 'message_meter.dart';
import 'open_socket.dart';

/// Why and how a [MessageSocket] ended.
final class SocketClose {
  const SocketClose(this.code, [this.reason = '']);

  /// WebSocket close code; 1005 when the peer sent none and 1006 when the
  /// connection was lost.
  final int code;
  final String reason;

  bool get wasLost => code == 1006;

  @override
  String toString() => reason.isEmpty ? '$code' : '$code $reason';
}

/// A bidirectional stream of text messages.
///
/// Implemented by network WebSockets and by in-memory pairs, which is what
/// lets the app's own UI speak to the runtime on this phone with exactly the
/// protocol a remote client uses.
abstract interface class MessageSocket {
  /// Incoming messages. Binary frames are decoded as UTF-8 text because some
  /// OpenClaw clients send JSON in binary frames. Single subscription; it ends
  /// when the socket closes, without an error.
  Stream<String> get messages;

  /// Completes when the socket has closed, whoever closed it.
  Future<SocketClose> get done;

  bool get isOpen;

  /// The negotiated WebSocket subprotocol, if any.
  String? get protocol;

  /// Queues [message]. Does nothing once the socket is closed.
  void send(String message);

  Future<void> close([int code = 1000, String reason = '']);
}

/// [MessageSocket] over a `dart:io` WebSocket, on either side.
final class IoMessageSocket implements MessageSocket {
  IoMessageSocket(this._socket, {MessageMeter? meter}) {
    _subscription = _socket.listen(
      (Object? frame) {
        meter?.delivered();
        switch (frame) {
          case final String text:
            _incoming.add(text);
          case final List<int> bytes:
            _incoming.add(utf8.decode(bytes, allowMalformed: true));
        }
      },
      onError: (Object _) {},
      onDone: _finish,
      cancelOnError: false,
    );
  }

  /// The longest message that is taken from a server. Whatever those we know
  /// send is far shorter. Without a limit, one of them could end the app by
  /// filling its memory, again after every start.
  static const int maxMessageBytes = 64 << 20;

  /// Opens a client connection, see [openWebSocket].
  static Future<IoMessageSocket> connect(
    Uri url, {
    Iterable<String> protocols = const [],
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
    KeepAlive? keepAlive,
    HttpClient? client,
    int longestMessage = maxMessageBytes,
  }) async {
    final meter = MessageMeter(longestMessage);
    // Closed by whoever gets the message socket.
    // ignore: close_sinks
    final socket = await openWebSocket(
      url,
      protocols: protocols,
      headers: headers,
      timeout: timeout,
      client: client,
      keepAlive: keepAlive,
      meter: meter,
    );
    return IoMessageSocket(socket, meter: meter);
  }

  final WebSocket _socket;
  final StreamController<String> _incoming = StreamController();
  final Completer<SocketClose> _done = Completer();
  late final StreamSubscription<Object?> _subscription;

  Future<bool>? _probe;

  /// Asks the other side once whether it is still there, and closes the socket
  /// when it does not answer within about twice [patience]. For a phone that has
  /// slept: its connections may have died without a word.
  Future<bool> probe({Duration patience = const Duration(seconds: 6)}) =>
      _probe ??= _ask(patience).whenComplete(() => _probe = null);

  Future<bool> _ask(Duration patience) async {
    if (!isOpen) return false;
    // Sends a ping after this time and waits as long for the answer.
    _socket.pingInterval = patience;
    final over = Completer<void>();
    final timer = Timer(patience * 2 + patience ~/ 4, over.complete);
    try {
      await Future.any([over.future, _done.future]);
    } finally {
      timer.cancel();
      _socket.pingInterval = null;
    }
    return isOpen;
  }

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<SocketClose> get done => _done.future;

  @override
  bool get isOpen => !_done.isCompleted && _socket.readyState == WebSocket.open;

  @override
  String? get protocol => _socket.protocol;

  @override
  void send(String message) {
    if (_socket.readyState == WebSocket.open) _socket.add(message);
  }

  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    if (_done.isCompleted) return;
    // A peer that vanished never answers the close frame. dart:io gives up
    // after five seconds; do not make callers wait for that.
    unawaited(_socket.close(code, _fitReason(reason)));
    await _done.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        _finish(SocketClose(code, reason));
        return SocketClose(code, reason);
      },
    );
  }

  void _finish([SocketClose? close]) {
    if (_done.isCompleted) return;
    _done.complete(
      close ??
          SocketClose(_socket.closeCode ?? 1006, _socket.closeReason ?? ''),
    );
    unawaited(_subscription.cancel());
    unawaited(_incoming.close());
  }

  /// A close reason may use at most 123 bytes of UTF-8.
  static String _fitReason(String reason) {
    if (utf8.encode(reason).length <= 123) return reason;
    var end = reason.length < 120 ? reason.length : 120;
    while (utf8.encode(reason.substring(0, end)).length > 120) {
      end--;
    }
    return reason.substring(0, end);
  }
}

/// Two in-memory sockets connected to each other.
final class MessageSocketPair {
  MessageSocketPair({String? protocol}) {
    final a = _MemorySocket(protocol);
    final b = _MemorySocket(protocol);
    a._peer = b;
    b._peer = a;
    client = a;
    server = b;
  }

  late final MessageSocket client;
  late final MessageSocket server;
}

final class _MemorySocket implements MessageSocket {
  _MemorySocket(this.protocol);

  late final _MemorySocket _peer;
  final StreamController<String> _incoming = StreamController();
  final Completer<SocketClose> _done = Completer();

  @override
  final String? protocol;

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<SocketClose> get done => _done.future;

  @override
  bool get isOpen => !_done.isCompleted;

  @override
  void send(String message) {
    if (isOpen && _peer.isOpen) _peer._incoming.add(message);
  }

  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    final close = SocketClose(code, reason);
    _finish(close);
    _peer._finish(close);
  }

  void _finish(SocketClose close) {
    if (_done.isCompleted) return;
    _done.complete(close);
    unawaited(_incoming.close());
  }
}
