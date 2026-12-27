import 'dart:async';

import '../wire/timers.dart';

/// Lets a loop sleep until a time or until something happens.
///
/// A [poke] that comes while nobody sleeps is remembered, so that the next
/// sleep ends at once instead of missing it.
final class WakeGate {
  WakeGate(this._timers);

  final TimerFactory _timers;
  Completer<void>? _sleeper;
  bool _poked = false;

  bool get isPoked => _poked;

  /// Forgets earlier pokes.
  void clear() => _poked = false;

  void poke() {
    _poked = true;
    final sleeper = _sleeper;
    if (sleeper != null && !sleeper.isCompleted) sleeper.complete();
  }

  /// Sleeps for [duration], or without limit if it is null. Returns early
  /// after a [poke].
  Future<void> sleep(Duration? duration) async {
    if (_poked) return;
    final sleeper = _sleeper = Completer<void>();
    final timer = duration == null
        ? null
        : _timers(duration, () {
            if (!sleeper.isCompleted) sleeper.complete();
          });
    await sleeper.future;
    timer?.cancel();
    _sleeper = null;
  }
}
