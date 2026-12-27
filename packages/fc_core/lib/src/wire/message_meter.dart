import 'dart:async';
import 'dart:typed_data';

import 'socket_wrapper.dart';

/// Limits what arrives over a WebSocket before a message is complete.
///
/// `dart:io` has a limit for a frame, but a message can have any number of
/// them, and all of it is kept until the last one has come.
final class MessageMeter {
  MessageMeter(this.limit);

  /// Bytes of one message.
  final int limit;

  /// What the system hands over at once can hold the end of one message and the
  /// beginning of the next.
  static const int _slack = 128 << 10;

  int _received = 0;

  /// Counts [bytes] that arrived. Returns whether they are still bearable.
  bool take(int bytes) => (_received += bytes) <= limit + _slack;

  /// A message is complete.
  void delivered() => _received = 0;
}

/// The socket below a WebSocket, which ends when [_meter] has had enough.
final class MeteredSocket extends SocketWrapper {
  MeteredSocket(super.inner, this._meter);

  final MessageMeter _meter;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => inner
      .where((chunk) {
        if (_meter.take(chunk.length)) return true;
        destroy();
        return false;
      })
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
}
