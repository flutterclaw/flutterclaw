import 'dart:io';

/// How the system finds out that the other end of a quiet connection has
/// vanished: it asks by itself after [idle], [probes] times, and then ends the
/// connection, which the program sees as an ordinary close.
///
/// This replaces pings with a timer. Such a timer wakes the process all day for
/// every connection, also for one that is anything but quiet. The questions of
/// the system need no process, and there are none while packets come in.
final class KeepAlive {
  const KeepAlive({
    this.idle = const Duration(minutes: 1),
    this.interval = const Duration(seconds: 20),
    this.probes = 3,
  });

  /// Quiet time before the first question.
  final Duration idle;

  /// Time between two questions without an answer.
  final Duration interval;
  final int probes;

  /// The most it takes until a dead connection is noticed.
  Duration get patience => idle + interval * probes;

  /// Tells the system. False where it cannot be told; then somebody else has to
  /// ask.
  bool applyTo(Socket socket) {
    final options = _options;
    if (options == null) return false;
    try {
      for (final (level, option, value) in options) {
        socket.setRawOption(RawSocketOption.fromInt(level, option, value));
      }
      return true;
    } on SocketException {
      return false; // Also when the connection is gone already.
    }
  }

  /// Level, name and value, from `<sys/socket.h>` and `<netinet/tcp.h>`.
  List<(int, int, int)>? get _options {
    final tcp = RawSocketOption.levelTcp;
    if (Platform.isAndroid || Platform.isLinux) {
      return [
        (1, 9, 1), // SOL_SOCKET, SO_KEEPALIVE
        (tcp, 4, idle.inSeconds), // TCP_KEEPIDLE
        (tcp, 5, interval.inSeconds), // TCP_KEEPINTVL
        (tcp, 6, probes), // TCP_KEEPCNT
        // Without it, what was sent to nobody is repeated for 15 minutes.
        (tcp, 18, patience.inMilliseconds), // TCP_USER_TIMEOUT
      ];
    }
    if (Platform.isIOS || Platform.isMacOS) {
      return [
        (0xffff, 0x0008, 1), // SOL_SOCKET, SO_KEEPALIVE
        (tcp, 0x10, idle.inSeconds), // TCP_KEEPALIVE
        (tcp, 0x101, interval.inSeconds), // TCP_KEEPINTVL
        (tcp, 0x102, probes), // TCP_KEEPCNT
        (tcp, 0x80, patience.inSeconds), // TCP_RXT_CONNDROPTIME
      ];
    }
    return null;
  }
}
