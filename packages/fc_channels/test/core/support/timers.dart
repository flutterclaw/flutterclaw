import 'dart:async';

/// Timers of a zone that did not fire yet.
final class TimerCount {
  final Set<Timer> _active = {};

  int get active => _active.length;
}

/// Runs [body] and counts the timers it creates. Those that end by themselves
/// or are cancelled do not count.
Future<T> countTimers<T>(Future<T> Function(TimerCount timers) body) {
  final count = TimerCount();
  return runZoned(
    () => body(count),
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) {
        late final _CountedTimer timer;
        timer = _CountedTimer(
          parent.createTimer(zone, duration, () {
            count._active.remove(timer);
            callback();
          }),
          count,
        );
        // A timer without a duration runs in this turn of the event loop.
        if (duration > Duration.zero) count._active.add(timer);
        return timer;
      },
      createPeriodicTimer: (self, parent, zone, period, callback) {
        final timer = _CountedTimer(
          parent.createPeriodicTimer(zone, period, callback),
          count,
        );
        count._active.add(timer);
        return timer;
      },
    ),
  );
}

final class _CountedTimer implements Timer {
  _CountedTimer(this._timer, this._count);

  final Timer _timer;
  final TimerCount _count;

  @override
  void cancel() {
    _count._active.remove(this);
    _timer.cancel();
  }

  @override
  bool get isActive => _timer.isActive;

  @override
  int get tick => _timer.tick;
}
