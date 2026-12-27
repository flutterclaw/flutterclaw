import 'dart:math';

import 'package:fc_core/fc_core.dart';

import 'connect_policy.dart';
import 'connection_config.dart';
import 'connection_status.dart';

/// Decides how long to wait before the next attempt.
final class RetrySchedule {
  RetrySchedule(this._timings, this._clock, Random? random)
    : _backoff = ReconnectBackoff(random: random);

  /// How long failures after an announced restart count as part of it.
  static const _restartWindow = Duration(minutes: 2);

  final ConnectionTimings _timings;
  final Clock _clock;
  final ReconnectBackoff _backoff;

  Duration? _restartingUntil;
  Duration? _pairingSince;
  int _pairingChecks = 0;

  /// The gateway let us in.
  void connected() {
    _pairingSince = null;
    _restartingUntil = null;
  }

  void disconnected({required Duration lifetime}) =>
      _backoff.connectionClosed(lifetime);

  /// Circumstances have changed: start from the shortest delay again.
  void reset() => _backoff.reset();

  /// The user asks again, which also starts a new pairing window.
  void restart() {
    _pairingSince = null;
    reset();
  }

  /// The usual random delay, longer after each failure.
  Duration next() => _backoff.next();

  /// The wait for [step], and the cause to show meanwhile.
  ({DisconnectCause cause, Duration wait}) after(RetryLater step) {
    final now = _clock.elapsed();
    if (step.cause == DisconnectCause.gatewayRestarting) {
      _restartingUntil = now + _restartWindow;
    }
    final restartingUntil = _restartingUntil;
    final isRestarting = restartingUntil != null && now < restartingUntil;
    final delay = next();
    return (
      cause: isRestarting ? DisconnectCause.gatewayRestarting : step.cause,
      wait: delay < step.atLeast ? step.atLeast : delay,
    );
  }

  /// The wait before the next look at a pending pairing request; null once the
  /// user has let it lie for too long.
  Duration? nextPairingCheck() {
    final now = _clock.elapsed();
    if (_pairingSince == null) _pairingChecks = 0;
    final since = _pairingSince ??= now;
    if (now - since >= _timings.pairingWindow) return null;
    final checks = _timings.pairingChecks;
    return checks[min(_pairingChecks++, checks.length - 1)];
  }
}
