import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Timers and a clock that move only when a test says so.
final class ManualTimers {
  final ManualClock clock = ManualClock();
  final List<_ManualTimer> _timers = [];

  int get running => _timers.where((timer) => timer.isActive).length;

  Timer call(Duration duration, void Function() onFire) {
    final timer = _ManualTimer(clock.elapsed() + duration, onFire);
    _timers.add(timer);
    return timer;
  }

  Timer periodic(Duration duration, void Function(Timer) onFire) {
    late final _ManualTimer timer;
    timer = _ManualTimer(
      clock.elapsed() + duration,
      () => onFire(timer),
      repeats: duration,
    );
    _timers.add(timer);
    return timer;
  }

  /// Lets time pass, and everything that waits for it happen.
  Future<void> elapse(Duration duration) async {
    await pumpEventQueue();
    final end = clock.elapsed() + duration;
    while (true) {
      final due = _timers.where((timer) => timer.isActive && timer.at <= end);
      if (due.isEmpty) break;
      final next = due.reduce((a, b) => b.at < a.at ? b : a);
      if (next.at > clock.elapsed()) clock.advance(next.at - clock.elapsed());
      next.fire();
      await pumpEventQueue();
    }
    clock.advance(end - clock.elapsed());
    await pumpEventQueue();
  }
}

final class _ManualTimer implements Timer {
  _ManualTimer(this.at, this._onFire, {this.repeats});

  Duration at;
  final Duration? repeats;
  final void Function() _onFire;

  @override
  bool isActive = true;
  @override
  int tick = 0;

  void fire() {
    tick++;
    if (repeats case final repeats?) {
      at += repeats;
    } else {
      isActive = false;
    }
    _onFire();
  }

  @override
  void cancel() => isActive = false;
}
