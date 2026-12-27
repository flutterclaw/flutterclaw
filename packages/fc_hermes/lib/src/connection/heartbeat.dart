import 'dart:async';

import 'package:fc_core/fc_core.dart';

/// Notices a connection that died without a word.
///
/// Asks for a sign of life at regular intervals and gives up after
/// [deadAfter] of silence. Anything the server sends counts. A phone that
/// slept fires its timer late; that is no proof of a dead connection, so one
/// more ping is granted before the verdict.
final class Heartbeat {
  Heartbeat({
    required this._ping,
    required this._onDead,
    required this._clock,
    this.interval = const Duration(seconds: 15),
    this.deadAfter = const Duration(seconds: 45),
  }) : _lastSign = _clock.elapsed();

  final Duration interval;
  final Duration deadAfter;
  final void Function() _ping;
  final void Function() _onDead;
  final Clock _clock;
  Timer? _timer;
  Duration _lastSign;
  Duration _armedAt = Duration.zero;
  bool _graceUsed = false;

  bool get isRunning => _timer != null;

  /// Records that something arrived.
  void sign() {
    _lastSign = _clock.elapsed();
    _graceUsed = false;
  }

  void start() {
    if (_timer != null) return;
    _lastSign = _clock.elapsed();
    _graceUsed = false;
    _arm();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _arm() {
    _armedAt = _clock.elapsed();
    _timer = Timer(interval, _tick);
  }

  void _tick() {
    final now = _clock.elapsed();
    if (now - _lastSign >= deadAfter) {
      final wasLate = now - _armedAt >= interval * 1.5;
      if (!wasLate || _graceUsed) {
        stop();
        _onDead();
        return;
      }
      _graceUsed = true;
    }
    _ping();
    _arm();
  }
}
