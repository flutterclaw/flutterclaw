import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../mail_failure.dart';
import 'mail_network.dart';

/// A connection to a mail server: lines and counted bytes, with a limit for how
/// much is read and for how long nothing comes.
final class MailSocket {
  MailSocket(this._socket, this._host, this._network) {
    _listen();
  }

  final String _host;
  final MailNetwork _network;
  Socket _socket;
  late StreamSubscription<Uint8List> _subscription;

  /// What has arrived and was not read yet, from [_at] on.
  Uint8List _buffer = Uint8List(0);
  int _at = 0;
  final List<Uint8List> _arrived = [];
  int _arrivedBytes = 0;
  Completer<void>? _news;
  bool _isOver = false;
  bool _isEncrypted = false;

  bool get isEncrypted => _isEncrypted;

  /// More than this waits in the network until somebody reads.
  static const int _maxWaiting = 1024 * 1024;

  void _listen() {
    _subscription = _socket.listen(
      (chunk) {
        _arrived.add(chunk);
        _arrivedBytes += chunk.length;
        if (_arrivedBytes > _maxWaiting && !_subscription.isPaused) {
          _subscription.pause();
        }
        _wake();
      },
      onError: (_) => _end(),
      onDone: _end,
      cancelOnError: true,
    );
    // What cannot be written any more shows when the answer is missing.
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

  /// Switches to TLS and checks that the server is who it should be.
  Future<void> encrypt() async {
    if (_isEncrypted) return;
    if (_at < _buffer.length || _arrived.isNotEmpty) {
      // Somebody on the way could have put these in, to have them taken for
      // the words of the encrypted server.
      throw MailFailure(MailProblem.noEncryption);
    }
    _subscription.pause();
    try {
      _socket = await SecureSocket.secure(
        _socket,
        host: _host,
        context: _network.trusted,
      ).timeout(_network.connectTime);
    } on TimeoutException {
      throw MailFailure(MailProblem.noAnswer);
    } on HandshakeException catch (error) {
      final text = '${error.message} ${error.osError?.message ?? ''}';
      throw MailFailure(
        text.contains('CERTIFICATE') || text.contains('certificate')
            ? MailProblem.certificate
            : MailProblem.noEncryption,
      );
    } on TlsException {
      throw MailFailure(MailProblem.certificate);
    } on SocketException {
      throw MailFailure(MailProblem.noAnswer);
    }
    _isEncrypted = true;
    _isOver = false;
    _listen();
  }

  /// The next line without its end. Throws when it is longer than [maxBytes], or
  /// when nothing comes for as long as [patience].
  Future<Uint8List> readLine({
    required int maxBytes,
    Duration? patience,
  }) async {
    var from = _at;
    while (true) {
      final end = _buffer.indexOf(10, from);
      if (end >= 0 && end - _at <= maxBytes) {
        final last = end > _at && _buffer[end - 1] == 13 ? end - 1 : end;
        final line = Uint8List.sublistView(_buffer, _at, last);
        _at = end + 1;
        return line;
      }
      final waiting = _buffer.length - _at;
      if (end >= 0 || waiting > maxBytes) {
        throw MailFailure(MailProblem.notUnderstood);
      }
      await _more(patience);
      from = _at + waiting;
    }
  }

  /// Exactly [count] bytes.
  Future<Uint8List> readBytes(int count) async {
    final out = Uint8List(count);
    var filled = 0;
    while (true) {
      final take = (_buffer.length - _at).clamp(0, count - filled);
      out.setRange(filled, filled + take, _buffer, _at);
      _at += take;
      filled += take;
      if (filled == count) return out;
      await _more();
    }
  }

  /// Waits until something new is in the buffer.
  Future<void> _more([Duration? patience]) async {
    while (_arrived.isEmpty) {
      if (_isOver) throw MailFailure(MailProblem.noAnswer);
      final news = _news ??= Completer<void>();
      if (_subscription.isPaused) _subscription.resume();
      await news.future.timeout(
        patience ?? _network.answerTime,
        onTimeout: () => throw MailFailure(MailProblem.noAnswer),
      );
    }
    final joined = BytesBuilder(copy: false);
    if (_at < _buffer.length) {
      joined.add(Uint8List.sublistView(_buffer, _at));
    }
    _arrived.forEach(joined.add);
    _arrived.clear();
    _arrivedBytes = 0;
    _buffer = joined.takeBytes();
    _at = 0;
    if (_subscription.isPaused) _subscription.resume();
  }

  /// Sends [bytes] in pieces, so that a slow network is not taken for a dead
  /// one.
  Future<void> write(List<int> bytes) async {
    const piece = 64 * 1024;
    try {
      for (var at = 0; at < bytes.length; at += piece) {
        final end = at + piece < bytes.length ? at + piece : bytes.length;
        _socket.add(bytes.sublist(at, end));
        await _socket.flush().timeout(_network.answerTime);
      }
    } on TimeoutException {
      throw MailFailure(MailProblem.noAnswer);
    } on SocketException {
      throw MailFailure(MailProblem.noAnswer);
    } on StateError {
      // The connection was closed while this was being sent.
      throw MailFailure(MailProblem.noAnswer);
    }
  }

  /// Ends the connection at once. Whoever still reads hears that there is no
  /// answer.
  void destroy() {
    _isOver = true;
    unawaited(_subscription.cancel());
    _socket.destroy();
    _wake();
  }
}
