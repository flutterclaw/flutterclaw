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

  /// The same after a sleep of the phone, which stays awake only for a moment.
  static const brief = Duration(seconds: 6);

  final Clock _clock;
  final void Function() _ping;
  final void Function() _lost;
  Duration _heardAt;

  /// Since when an answer is waited for.
  Duration? _askedAt;
  Completer<bool>? _checking;
  late Timer _timer;

  /// Something arrived, no matter what.
  void heard() {
    _heardAt = _clock.elapsed();
    if (_askedAt == null) return;
    _askedAt = null;
    _wait(quiet);
    _checked(isThere: true);
  }

  void stop() {
    _timer.cancel();
    _checked(isThere: false);
  }

  /// Finds out now whether the server is there. While the phone slept the timer
  /// stood still, so the last answer can be hours old or overdue.
  Future<bool> check() async {
    final now = _clock.elapsed();
    if (_askedAt case final asked? when now - asked >= patience) {
      _giveUp();
      return false;
    }
    if (now - _heardAt < brief) return true;
    final checking = _checking ??= Completer();
    if (_askedAt == null) _ask();
    _wait(brief);
    return checking.future;
  }

  void _checked({required bool isThere}) {
    _checking?.complete(isThere);
    _checking = null;
  }

  void _giveUp() {
    _checked(isThere: false);
    _lost();
  }

  void _ask() {
    _askedAt = _clock.elapsed();
    _ping();
  }

  void _wait(Duration duration) {
    _timer.cancel();
    _timer = Timer(duration, _look);
  }

  void _look() {
    if (_askedAt != null) return _giveUp();
    final left = _heardAt + quiet - _clock.elapsed();
    if (left > Duration.zero) return _wait(left);
    _wait(patience);
    _ask();
  }
}
