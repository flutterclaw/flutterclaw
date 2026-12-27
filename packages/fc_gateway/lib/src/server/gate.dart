import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'network.dart';

final Logger _log = Logger('fc.gateway.http');

/// Merges the sockets of several addresses into one server socket, and knows
/// who is connected.
///
/// Anybody on the network can open connections, so they are few, and those of
/// strangers make room: when there is no place left, the oldest one that showed
/// no valid credential ends. Programs on this phone have places that the network
/// cannot take, and the other way round.
final class Gate extends StreamView<Socket> implements ServerSocket {
  factory Gate() => Gate._(StreamController(sync: true));

  Gate._(this._accepted) : super(_accepted.stream);

  /// A desktop client opens some twenty at once when it starts.
  static const int _maxRemote = 72;

  /// For one address, and for all programs on this phone together: they can
  /// come from any address of it.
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
    final int port;
    try {
      from = socket.remoteAddress;
      port = socket.remotePort;
    } on SocketException {
      // Closed before we got to it.
      socket.destroy();
      return;
    }
    final isLocal = isLoopbackAddress(from) || isOwn(from);
    final counted = _CountedSocket(
      socket,
      from: from,
      fromPort: port,
      name: isLocal ? '' : plainAddress(from),
      onOver: _open.remove,
    );
    if (!_makeRoom(_maxPerAddress, (other) => other.name == counted.name) ||
        !isLocal && !_makeRoom(_maxRemote, (other) => !other.isLocal)) {
      _log.warning('Too many connections, one was refused');
      counted.destroy();
      return;
    }
    _open.add(counted);
    onAccepted?.call();
    _accepted.add(counted);
  }

  /// Whether one more fits among those that [counts] is true for, of which
  /// there may be [most]. Ends the connection of a stranger if that helps.
  bool _makeRoom(int most, bool Function(_CountedSocket other) counts) {
    final held = _open.where(counts);
    if (held.length < most) return true;
    final stranger = held.where((other) => other.isStranger).firstOrNull;
    if (stranger == null) return false;
    _log.fine('Too many connections, the one of a stranger ended');
    stranger.destroy();
    return true;
  }

  /// The connection from [port] of [from], if it is still open.
  Visitor? visitor(InternetAddress from, int port) => _open
      .where((socket) => socket.fromPort == port && socket.from == from)
      .firstOrNull;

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

/// Who is at the other end of a connection.
abstract interface class Visitor {
  /// The headers of a request are complete. Its body is counted by who reads it.
  void asked();

  /// What comes next are the headers of another request.
  void answered();

  /// It showed a valid credential.
  void signedIn();
}

/// Tells when a connection is over. The `done` of a socket does not complete
/// when it is destroyed.
final class _CountedSocket extends SocketWrapper implements Visitor {
  _CountedSocket(
    super.inner, {
    required this.from,
    required this.fromPort,
    required this.name,
    required this._onOver,
  }) {
    unawaited(
      inner.done.then(
        (_) => _onOver(this),
        onError: (Object _) => _onOver(this),
      ),
    );
  }

  /// The longest headers of a stranger. `dart:io` alone would keep a megabyte of
  /// them for every connection.
  static const int _maxHeaders = 128 * 1024;
  static const List<int> _endOfHeaders = [13, 10, 13, 10];

  /// A socket forgets where it came from once it is closed.
  final InternetAddress from;
  final int fromPort;

  /// The address as text. Empty for programs on this phone.
  final String name;

  /// May be called more than once.
  final void Function(_CountedSocket socket) _onOver;

  bool isStranger = true;

  /// Headers that have arrived so far. Null while a body does.
  int? _headers = 0;

  /// How much of [_endOfHeaders] came last.
  int _matched = 0;

  bool get isLocal => name.isEmpty;

  @override
  void asked() => _headers = null;

  @override
  void answered() {
    _headers = 0;
    _matched = 0;
  }

  @override
  void signedIn() => isStranger = false;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => inner
      .where(_isBearable)
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  bool _isBearable(Uint8List chunk) {
    final before = _headers;
    if (!isStranger || before == null) return true;
    final end = _endIn(chunk);
    _headers = end == null ? before + chunk.length : null;
    if (before + (end ?? chunk.length) <= _maxHeaders) return true;
    _log.fine('The headers of a stranger are too long');
    destroy();
    return false;
  }

  /// Where the headers end in [chunk], or null.
  int? _endIn(Uint8List chunk) {
    for (var i = 0; i < chunk.length; i++) {
      if (chunk[i] == _endOfHeaders[_matched]) {
        if (++_matched < _endOfHeaders.length) continue;
        _matched = 0;
        return i + 1;
      }
      _matched = chunk[i] == _endOfHeaders.first ? 1 : 0;
    }
    return null;
  }

  @override
  void destroy() {
    super.destroy();
    _onOver(this);
  }
}
