import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';

import 'reconnect_policy.dart';

/// When a channel may try to connect again. Without a network there is no
/// timer: whoever hears that it is back calls [lookAgain].
final class AttemptSchedule {
  AttemptSchedule({
    required this._clock,
    required Random random,
    required this._longestRetry,
    required this._isOnline,
  }) : _policy = ReconnectPolicy(random: random);

  final Clock _clock;
  final ReconnectPolicy _policy;

  /// The longest wait between two attempts that the phone can afford now.
  final Duration Function() _longestRetry;
  final bool Function() _isOnline;

  /// In the time of [Clock.elapsed].
  Duration _nextAttempt = Duration.zero;

  /// The service asked to wait until then, whatever happens on the phone.
  Duration _notBefore = Duration.zero;
  Completer<void>? _nudge;

  /// Whether the service still wants to be left alone.
  bool get isHeldBack => _clock.elapsed() < _notBefore;

  /// How long the next attempt has to wait. Not positive when it is due.
  Duration get wait {
    final due = _nextAttempt > _notBefore ? _nextAttempt : _notBefore;
    return due - _clock.elapsed();
  }

  /// Forgets all that was waited for, for a new setup.
  void startOver() {
    _notBefore = Duration.zero;
    sooner();
  }

  /// Something changed on the phone: the next attempt need not wait, unless the
  /// service asked for it.
  void sooner() {
    _policy.reset();
    _nextAttempt = Duration.zero;
  }

  void holdBack(Duration wait) => _notBefore = _clock.elapsed() + wait;

  /// An attempt ended: the next one waits longer than the one before.
  void failed() =>
      _nextAttempt = _clock.elapsed() + _policy.next(_longestRetry());

  void connectionLasted(Duration time) => _policy.connectionClosed(time);

  /// Makes a running [untilDue] see what changed, or that its time has passed
  /// while the phone was asleep.
  void lookAgain() {
    _nudge?.complete();
    _nudge = null;
  }

  /// Waits for the network and then for the time of the next attempt. Without a
  /// network no time is measured.
  Future<void> untilDue(CancelToken cancel) async {
    while (true) {
      cancel.throwIfCancelled();
      final wait = this.wait;
      final isOnline = _isOnline();
      if (isOnline && wait <= Duration.zero) return;
      final nudge = _nudge = Completer<void>();
      var isOver = false;
      final timer = isOnline
          ? Timer(wait, () {
              isOver = true;
              if (!nudge.isCompleted) nudge.complete();
            })
          : null;
      try {
        await cancel.race(nudge.future);
      } finally {
        timer?.cancel();
        if (identical(_nudge, nudge)) _nudge = null;
      }
      if (isOver) return;
    }
  }
}
