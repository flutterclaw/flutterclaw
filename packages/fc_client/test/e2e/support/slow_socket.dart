import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// A connection on which everything takes a moment, in its order.
final class SlowSocket implements MessageSocket {
  SlowSocket(this._socket, this._delay, this._tell) {
    _socket.messages.listen((message) {
      onTheirWay++;
      _arriving = _arriving.then((_) async {
        onTheirWay--;
        final delay = _delay();
        if (delay > Duration.zero) await Future<void>.delayed(delay);
        if (_isOpen) _tell?.call(message);
        if (_isOpen) _messages.add(message);
      });
    }, onDone: () => _arriving = _arriving.then((_) => _end()));
  }

  final MessageSocket _socket;
  final Duration Function() _delay;
  final void Function(String)? _tell;
  final StreamController<String> _messages = StreamController();
  Future<void> _arriving = Future.value();
  int onTheirWay = 0;
  bool _isOpen = true;

  void _end() {
    if (!_isOpen) return;
    _isOpen = false;
    unawaited(_messages.close());
  }

  @override
  Stream<String> get messages => _messages.stream;

  @override
  Future<SocketClose> get done => _socket.done;

  @override
  bool get isOpen => _isOpen && _socket.isOpen;

  @override
  String? get protocol => _socket.protocol;

  @override
  void send(String message) => _socket.send(message);

  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    _end();
    await _socket.close(code, reason);
  }
}

/// [message] for people who read the story of a failure.
String brief(String message) {
  final json = (jsonDecode(message) as Map).cast<String, Object?>();
  final params = (json['params'] as Map?)?.cast<String, Object?>();
  final text = params == null || json['method'] != 'event'
      ? message
      : '${params['type']} seq ${params['seq']} gen '
            '${params['execution_generation']} ${jsonEncode(params['payload'])}';
  return text.length > 420 ? '${text.substring(0, 420)}…' : text;
}
