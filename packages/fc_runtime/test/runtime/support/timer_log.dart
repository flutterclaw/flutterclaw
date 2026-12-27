import 'dart:async';

/// Records the timers of everything that runs in it, to prove that an idle
/// runtime sets none.
final class TimerLog {
  final Set<Timer> _active = {};

  /// Where periodic timers were created.
  final List<StackTrace> periodic = [];

  /// Timers that are still running.
  int get active => _active.length;

  /// Runs [body]. A timer of [skipped], by default the pause before the
  /// housekeeping, fires at once.
  R run<R>(
    R Function() body, {
    Duration skipped = const Duration(seconds: 20),
  }) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) {
        late final _Recorded timer;
        final inner = parent.createTimer(
          zone,
          duration == skipped ? Duration.zero : duration,
          () {
            _active.remove(timer);
            callback();
          },
        );
        timer = _Recorded(inner, _active.remove);
        _active.add(timer);
        return timer;
      },
      createPeriodicTimer: (self, parent, zone, period, callback) {
        periodic.add(StackTrace.current);
        return parent.createPeriodicTimer(zone, period, callback);
      },
    ),
  );
}

final class _Recorded implements Timer {
  _Recorded(this._inner, this._onCancel);

  final Timer _inner;
  final void Function(Timer timer) _onCancel;

  @override
  void cancel() {
    _inner.cancel();
    _onCancel(this);
  }

  @override
  bool get isActive => _inner.isActive;

  @override
  int get tick => _inner.tick;
}
