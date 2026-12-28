import 'dart:async';

import 'package:fc_core/fc_core.dart';

/// Timers that fire when [advance] moves [clock] past them.
final class FakeTime {
  FakeTime([DateTime? start]) : clock = ManualClock(start);

  final ManualClock clock;
  final List<_FakeTimer> _timers = [];

  /// How many timers are armed; zero means the code under test is idle.
  int get armed => _timers.length;

  Timer timer(Duration delay, void Function() onTimer) {
    final timer = _FakeTimer(this, clock.elapsed() + delay, onTimer);
    _timers.add(timer);
    return timer;
  }

  /// Moves time on, firing timers in order and letting the code run in
  /// between.
  Future<void> advance(Duration duration) async {
    final end = clock.elapsed() + duration;
    await settle();
    while (true) {
      final due = _timers.where((t) => t.due <= end).toList()
        ..sort((a, b) => a.due.compareTo(b.due));
      if (due.isEmpty) break;
      final next = due.first;
      _timers.remove(next);
      if (next.due > clock.elapsed()) clock.advance(next.due - clock.elapsed());
      next.onTimer();
      await settle();
    }
    clock.advance(end - clock.elapsed());
    await settle();
  }
}

/// Lets everything run that does not wait for a timer. Signing uses real
/// asynchronous work, hence the generous number of turns.
Future<void> settle([int turns = 12]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Waits until [condition] holds, for work that other isolates have a part in.
Future<void> until(bool Function() condition) async {
  while (!condition()) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

final class _FakeTimer implements Timer {
  _FakeTimer(this._time, this.due, this.onTimer);

  final FakeTime _time;
  final Duration due;
  final void Function() onTimer;

  @override
  void cancel() => _time._timers.remove(this);

  @override
  bool get isActive => _time._timers.contains(this);

  @override
  int get tick => isActive ? 0 : 1;
}
