import 'dart:async';

import 'package:fc_core/fc_core.dart';

/// Time that only moves when a test says so, for timers and [clock] together.
final class FakeTime {
  final ManualClock clock = ManualClock();
  final List<_FakeTimer> _timers = [];

  /// Runs [body] with timers that wait for [elapse].
  Future<void> run(Future<void> Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) =>
          _start(duration, () => zone.runGuarded(callback)),
      createPeriodicTimer: (self, parent, zone, duration, callback) =>
          throw UnsupportedError('Periodic timers waste energy'),
    ),
  );

  /// Timers that wait. An idle client must have none.
  int get pending => _timers.length;

  /// The time until the next timer fires.
  Duration? get untilNext => _timers.isEmpty
      ? null
      : _timers.map((timer) => timer.due).reduce((a, b) => a < b ? a : b) -
            clock.elapsed();

  /// Lets [duration] pass, firing timers in order.
  Future<void> elapse(Duration duration) async {
    final end = clock.elapsed() + duration;
    await settle();
    while (true) {
      _FakeTimer? next;
      for (final timer in _timers) {
        if (timer.due <= end && (next == null || timer.due < next.due)) {
          next = timer;
        }
      }
      if (next == null) break;
      if (next.due > clock.elapsed()) {
        clock.advance(next.due - clock.elapsed());
      }
      next.fire();
      await settle();
    }
    clock.advance(end - clock.elapsed());
  }

  /// Lets everything happen that needs no time.
  Future<void> settle() async {
    for (var i = 0; i < 12; i++) {
      await Zone.root.run(() => Future<void>.delayed(Duration.zero));
    }
  }

  Timer _start(Duration duration, void Function() callback) {
    final timer = _FakeTimer(
      this,
      clock.elapsed() + (duration.isNegative ? Duration.zero : duration),
      callback,
    );
    _timers.add(timer);
    return timer;
  }
}

final class _FakeTimer implements Timer {
  _FakeTimer(this._time, this.due, this._callback);

  final FakeTime _time;
  final Duration due;
  final void Function() _callback;
  int _ticks = 0;

  void fire() {
    _time._timers.remove(this);
    _ticks++;
    _callback();
  }

  @override
  void cancel() => _time._timers.remove(this);

  @override
  bool get isActive => _time._timers.contains(this);

  @override
  int get tick => _ticks;
}
