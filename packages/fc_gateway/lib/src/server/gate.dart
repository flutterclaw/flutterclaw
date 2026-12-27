import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';

import 'network.dart';
import 'socket_wrapper.dart';

final Logger _log = Logger('fc.gateway.http');

/// Merges the sockets of several addresses into one server socket, and knows
/// who is connected.
final class Gate extends StreamView<Socket> implements ServerSocket {
  factory Gate() => Gate._(StreamController(sync: true));

  Gate._(this._accepted) : super(_accepted.stream);

  /// A desktop client opens some twenty at once when it starts.
  static const int _maxConnections = 96;
  static const int _maxPerAddress = 48;

  final StreamController<Socket> _accepted;
  final Map<String, ServerSocket> _bound = {};
  final Set<_CountedSocket> _open = {};
  int? _port;
  void Function()? onAccepted;

  int get connectionCount => _open.length;

  bool get isBound => _bound.isNotEmpty;

  List<InternetAddress> get addresses => [
    for (final socket in _bound.values) socket.address,
  ];

  /// Whether [address] is one of this phone. Who connects to an address of the
  /// phone from the phone itself comes from that same address.
  bool isOwn(InternetAddress address) {
    final name = plainAddress(address);
    return _bound.values.any((own) => plainAddress(own.address) == name);
  }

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
          // Every address gets the same port, now and later, also when the
          // system chose it.
          _port ?? port,
          backlog: 16,
        );
        _port = socket.port;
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

  /// Ends connections without a word.
  void cutOff({required bool onlyRemote}) {
    for (final socket in [..._open]) {
      if (!onlyRemote || !isLoopbackAddress(socket.from)) socket.destroy();
    }
  }

  void _onSocket(Socket socket) {
    final InternetAddress from;
    try {
      from = socket.remoteAddress;
    } on SocketException {
      // Closed before we got to it.
      socket.destroy();
      return;
    }
    final name = plainAddress(from);
    final held = _open.where((other) => plainAddress(other.from) == name);
    if (_open.length >= _maxConnections || held.length >= _maxPerAddress) {
      _log.warning('Too many connections, one was refused');
      socket.destroy();
      return;
    }
    final counted = _CountedSocket(socket, from: from, onOver: _open.remove);
    _open.add(counted);
    onAccepted?.call();
    _accepted.add(counted);
  }

  @override
  InternetAddress get address => _bound.isEmpty
      ? InternetAddress.loopbackIPv4
      : _bound.values.first.address;

  @override
  int get port => _port ?? 0;

  @override
  Future<ServerSocket> close() async {
    await unbindAll();
    return this;
  }
}

/// Tells when a connection is over. The `done` of a socket does not complete
/// when it is destroyed.
final class _CountedSocket extends SocketWrapper {
  _CountedSocket(super.inner, {required this.from, required this._onOver}) {
    unawaited(
      inner.done.then(
        (_) => _onOver(this),
        onError: (Object _) => _onOver(this),
      ),
    );
  }

  /// A socket forgets where it came from once it is closed.
  final InternetAddress from;

  /// May be called more than once.
  final void Function(_CountedSocket socket) _onOver;

  @override
  void destroy() {
    super.destroy();
    _onOver(this);
  }
}
