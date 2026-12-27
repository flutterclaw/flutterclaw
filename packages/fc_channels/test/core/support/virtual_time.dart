import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// Time that passes only when a test says so, for whatever runs in [zone].
final class VirtualTime implements Clock {
  static final DateTime _start = DateTime.utc(2027);
  Duration _elapsed = Duration.zero;
  final Set<_VirtualTimer> _timers = {};

  @override
  DateTime now() => _start.add(_elapsed);

  @override
  Duration elapsed() => _elapsed;

  /// Timers that wait.
  int get timers => _timers.length;

  T zone<T>(T Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) =>
          duration <= Duration.zero
          ? parent.createTimer(zone, duration, callback)
          : _VirtualTimer(this, _elapsed + duration, callback),
    ),
  );

  /// Lets [duration] go by, with everything that is due in it.
  Future<void> pass(Duration duration) async {
    final end = _elapsed + duration;
    while (true) {
      await pumpEventQueue(times: 5);
      final due = _timers.where((timer) => timer.at <= end).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      _elapsed = due.first.at;
      _timers.remove(due.first);
      due.first.callback();
    }
    _elapsed = end;
  }
}

final class _VirtualTimer implements Timer {
  _VirtualTimer(this._time, this.at, this.callback) {
    _time._timers.add(this);
  }

  final VirtualTime _time;
  final Duration at;
  final void Function() callback;

  @override
  void cancel() => _time._timers.remove(this);

  @override
  bool get isActive => _time._timers.contains(this);

  @override
  int get tick => isActive ? 0 : 1;
}
