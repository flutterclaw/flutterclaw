import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'test_certificate.dart';

/// The other end of a connection, for the servers the tests play.
final class MailPeer {
  MailPeer(this._socket) {
    _listen();
  }

  Socket _socket;
  late StreamSubscription<Uint8List> _subscription;
  final List<int> _buffer = [];
  Completer<void>? _news;
  bool _isOver = false;
  bool isEncrypted = false;

  bool get isOpen => !_isOver;

  void _listen() {
    _subscription = _socket.listen(
      (chunk) {
        _buffer.addAll(chunk);
        _wake();
      },
      onError: (_) => _end(),
      onDone: _end,
    );
    _socket.done.ignore();
  }

  void _end() {
    _isOver = true;
    _wake();
  }

  void _wake() {
    final news = _news;
    _news = null;
    news?.complete();
  }

  /// Switches to TLS, as the server.
  Future<void> encrypt() async {
    _subscription.pause();
    _socket = await SecureSocket.secureServer(
      _socket,
      TestCertificate.server(),
      bufferedData: _buffer.isEmpty ? null : [..._buffer],
    );
    _buffer.clear();
    isEncrypted = true;
    _listen();
  }

  /// The next line without its end, or null when the client is gone.
  Future<String?> readLine() async {
    while (true) {
      final end = _buffer.indexOf(10);
      if (end >= 0) {
        final line = utf8.decode(
          _buffer.sublist(0, end > 0 && _buffer[end - 1] == 13 ? end - 1 : end),
          allowMalformed: true,
        );
        _buffer.removeRange(0, end + 1);
        return line;
      }
      if (!await _more()) return null;
    }
  }

  Future<Uint8List?> readBytes(int count) async {
    while (_buffer.length < count) {
      if (!await _more()) return null;
    }
    final bytes = Uint8List.fromList(_buffer.sublist(0, count));
    _buffer.removeRange(0, count);
    return bytes;
  }

  Future<bool> _more() async {
    if (_isOver) return false;
    await (_news ??= Completer<void>()).future;
    return true;
  }

  void say(String line) => sayBytes(utf8.encode('$line\r\n'));

  void sayBytes(List<int> bytes) {
    if (!_isOver) _socket.add(bytes);
  }

  Future<void> close() async {
    _isOver = true;
    await _subscription.cancel();
    _socket.destroy();
    _wake();
  }
}

/// Listens on this machine and plays [serve] for everybody who connects.
Future<ServerSocket> listenFor(
  Future<void> Function(MailPeer peer) serve, {
  required bool startsPlain,
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((socket) async {
    final peer = MailPeer(socket);
    try {
      if (!startsPlain) await peer.encrypt();
      await serve(peer);
    } on Object {
      // The client left, or did not like the certificate.
    } finally {
      await peer.close();
    }
  });
  return server;
}
