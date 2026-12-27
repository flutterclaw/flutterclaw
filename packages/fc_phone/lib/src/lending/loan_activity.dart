import 'dart:async';

import 'package:fc_core/fc_core.dart';

/// Keeps what is announced about a loan still while requests are answered.
///
/// A server cancels requests, and forgets their results, when the announcement
/// changes: an OpenClaw gateway because the phone has to connect again, a
/// Hermes server because it takes it for a withdrawal. The first use of an
/// ability often changes it, because the system asks for its permission then.
final class LoanActivity {
  LoanActivity({
    required this._clock,
    required this._publish,
    this._timers = Timer.new,
  });

  /// For what makes no agent lose anything.
  static const Duration calm = Duration(minutes: 1);

  /// For what an agent may not use any more. The gate refuses it already; this
  /// only lets the answer that says so arrive first.
  static const Duration soon = Duration(seconds: 2);

  final Clock _clock;

  /// Announces what is true now.
  final void Function() _publish;
  final Timer Function(Duration, void Function()) _timers;
  int _running = 0;
  Duration? _lastEnd;
  Timer? _timer;

  /// Whether a change waits, and whether it waits for no request.
  bool _isWaiting = false;
  bool _isUrgent = false;
  bool _isClosed = false;

  Future<T> during<T>(Future<T> Function() work) async {
    _running++;
    try {
      return await work();
    } finally {
      _running--;
      _lastEnd = _clock.elapsed();
      _plan();
    }
  }

  /// Announces a change: at once while no agent does anything, and otherwise
  /// after a pause, which [isUrgent] makes short.
  void announce({required bool isUrgent}) {
    _isWaiting = true;
    if (isUrgent && !_isUrgent) {
      _isUrgent = true;
      _timer?.cancel();
      _timer = null;
    }
    _plan();
  }

  void _plan() {
    if (!_isWaiting || _isClosed) return;
    // One that is urgent does not wait longer because more is asked for.
    if (_isUrgent && _timer != null) return;
    _timer?.cancel();
    _timer = null;
    if (_running > 0 && !_isUrgent) return;
    final pause = _isUrgent ? soon : calm;
    final now = _clock.elapsed();
    final end = _running > 0 ? now : _lastEnd;
    final left = end == null ? Duration.zero : end + pause - now;
    if (left <= Duration.zero) return _fire();
    _timer = _timers(left, _fire);
  }

  void _fire() {
    _timer?.cancel();
    _timer = null;
    _isWaiting = _isUrgent = false;
    if (!_isClosed) _publish();
  }

  void close() {
    _isClosed = true;
    _timer?.cancel();
  }
}
