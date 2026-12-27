import 'dart:async';
import 'dart:io';

/// A line between a client and a server that can be cut like a real one.
final class CuttableLine {
  CuttableLine._(this._server, this._targetPort);

  static Future<CuttableLine> to(int port) async {
    final line = CuttableLine._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      port,
    );
    line._server.listen(line._accept);
    return line;
  }

  final ServerSocket _server;
  final int _targetPort;
  final Set<Socket> _open = {};
  bool _isDown = false;

  int get port => _server.port;

  Future<void> _accept(Socket client) async {
    if (_isDown) {
      client.destroy();
      return;
    }
    final server = await Socket.connect('127.0.0.1', _targetPort);
    _join(client, server);
    _join(server, client);
  }

  void _join(Socket from, Socket to) {
    _open.add(from);
    void end() {
      _open.remove(from);
      from.destroy();
      to.destroy();
    }

    from.listen(to.add, onError: (Object _) => end(), onDone: end);
    // Writing to a socket that is gone reports here.
    from.done.catchError((Object _) => end()).ignore();
  }

  /// Breaks all connections and refuses new ones until [restore].
  void cut() {
    _isDown = true;
    for (final socket in _open.toList()) {
      socket.destroy();
    }
    _open.clear();
  }

  void restore() => _isDown = false;

  Future<void> close() async {
    cut();
    await _server.close();
  }
}
