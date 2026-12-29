import 'dart:async';

import 'package:fc_core/fc_core.dart';

/// Notices that the server is gone, and shows the server that this phone is not.
///
/// It asks only after nothing has arrived for [quiet], so a busy connection has
/// no timer that does more than look at the clock.
final class Heartbeat {
  /// [ping] asks something that the server answers, and [lost] is told when no
  /// answer came. [stop] has to be called with the end of the connection.
  Heartbeat(this._clock, {required this._ping, required this._lost})
    : _heardAt = _clock.elapsed() {
    _timer = Timer(quiet, _look);
  }

  static const quiet = Duration(seconds: 30);

  /// How long an answer may take. A phone that comes out of a tunnel needs some
  /// seconds.
  static const patience = Duration(seconds: 20);

  final Clock _clock;
  final void Function() _ping;
  final void Function() _lost;
  Duration _heardAt;
  bool _hasAsked = false;
  late Timer _timer;

  /// Something arrived, no matter what.
  void heard() {
    _heardAt = _clock.elapsed();
    if (!_hasAsked) return;
    _hasAsked = false;
    _wait(quiet);
  }

  void stop() => _timer.cancel();

  void _wait(Duration duration) {
    _timer.cancel();
    _timer = Timer(duration, _look);
  }

  void _look() {
    if (_hasAsked) return _lost();
    final left = _heardAt + quiet - _clock.elapsed();
    if (left > Duration.zero) return _wait(left);
    _hasAsked = true;
    _wait(patience);
    _ping();
  }
}
