import 'dart:async';
import 'dart:isolate';

import 'message_socket.dart';

/// Multiplexes [MessageSocket]s over the ports that join two isolates.
///
/// One side creates the link with [IsolateLink.listen], hands [sendPort] to the
/// other isolate, and that side completes it with [IsolateLink.attach]. Either
/// side can then [open] named sockets; the other receives them on [incoming].
final class IsolateLink {
  IsolateLink._(this._receive) {
    _subscription = _receive.listen(_onMessage);
  }

  /// Creates the first half. [ready] completes when the other half attaches.
  factory IsolateLink.listen() => IsolateLink._(ReceivePort('fc.link'));

  /// Creates the second half and connects it to [remote].
  factory IsolateLink.attach(SendPort remote) {
    final link = IsolateLink._(ReceivePort('fc.link'));
    link
      .._remote = remote
      .._send(_Hello(link._receive.sendPort))
      .._markReady();
    return link;
  }

  final ReceivePort _receive;
  late final StreamSubscription<Object?> _subscription;
  final Completer<void> _ready = Completer();
  final StreamController<LinkedSocket> _incoming = StreamController();
  final Map<int, LinkedSocket> _sockets = {};
  SendPort? _remote;
  int _nextId = 0;
  bool _closed = false;

  SendPort get sendPort => _receive.sendPort;

  Future<void> get ready => _ready.future;

  /// Sockets opened by the other isolate.
  Stream<LinkedSocket> get incoming => _incoming.stream;

  /// Opens a socket called [name]. The name tells the other side what the
  /// socket is for. Messages sent before the link is ready are kept. After
  /// [close] the socket is closed from the beginning.
  LinkedSocket open(String name) {
    // The two halves number their sockets independently: the attached half uses
    // odd ids and the listening half even ones.
    final id = (_nextId++ * 2) + (_isAttached ? 1 : 0);
    final socket = LinkedSocket._(this, id, name);
    if (_closed) return socket.._finish(const SocketClose(1001, 'link closed'));
    _sockets[id] = socket;
    _whenReady(() => _send(_Open(id, name)));
    return socket;
  }

  bool _isAttached = false;

  void _markReady() {
    _isAttached = _remote != null && !_ready.isCompleted;
    if (!_ready.isCompleted) _ready.complete();
  }

  void _whenReady(void Function() action) {
    if (_remote != null) {
      action();
    } else {
      unawaited(_ready.future.then((_) => action()));
    }
  }

  void _send(Object message) => _remote?.send(message);

  void _onMessage(Object? message) {
    switch (message) {
      case _Hello(:final port):
        _remote = port;
        if (!_ready.isCompleted) _ready.complete();
      case _Open(:final id, :final name):
        final socket = LinkedSocket._(this, id, name);
        _sockets[id] = socket;
        _incoming.add(socket);
      case _Data(:final id, :final text):
        _sockets[id]?._incoming.add(text);
      case _Close(:final id, :final code, :final reason):
        _sockets.remove(id)?._finish(SocketClose(code, reason));
      case _:
        break;
    }
  }

  /// Closes every socket and the link itself.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final socket in List.of(_sockets.values)) {
      await socket.close(1001, 'link closed');
    }
    await _subscription.cancel();
    _receive.close();
    // Not awaited: without a listener it would never complete.
    unawaited(_incoming.close());
  }
}

/// A [MessageSocket] whose other end lives in another isolate.
final class LinkedSocket implements MessageSocket {
  LinkedSocket._(this._link, this._id, this.name);

  final IsolateLink _link;
  final int _id;

  /// What the socket is for, chosen by the side that opened it.
  final String name;
  final StreamController<String> _incoming = StreamController();
  final Completer<SocketClose> _done = Completer();

  @override
  String? get protocol => null;

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<SocketClose> get done => _done.future;

  @override
  bool get isOpen => !_done.isCompleted;

  @override
  void send(String message) {
    if (isOpen) _link._whenReady(() => _link._send(_Data(_id, message)));
  }

  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    if (!isOpen) return;
    _link
      .._whenReady(() => _link._send(_Close(_id, code, reason)))
      .._sockets.remove(_id);
    _finish(SocketClose(code, reason));
  }

  void _finish(SocketClose close) {
    if (_done.isCompleted) return;
    _done.complete(close);
    unawaited(_incoming.close());
  }
}

final class _Hello {
  const _Hello(this.port);
  final SendPort port;
}

final class _Open {
  const _Open(this.id, this.name);
  final int id;
  final String name;
}

final class _Data {
  const _Data(this.id, this.text);
  final int id;
  final String text;
}

final class _Close {
  const _Close(this.id, this.code, this.reason);
  final int id;
  final int code;
  final String reason;
}
