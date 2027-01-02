import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// Time that passes only when a test says so, for whatever runs in [zone].
final class VirtualTime {
  final ManualClock clock = ManualClock();
  final Set<_VirtualTimer> _timers = {};

  T zone<T>(T Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) =>
          duration <= Duration.zero
          ? parent.createTimer(zone, duration, callback)
          : _VirtualTimer(this, clock.elapsed() + duration, callback),
    ),
  );

  /// Lets [duration] go by, with everything that is due in it.
  Future<void> pass(Duration duration) async {
    final end = clock.elapsed() + duration;
    while (true) {
      await pumpEventQueue();
      final due = _timers.where((timer) => timer.at <= end).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      if (due.first.at > clock.elapsed()) {
        clock.advance(due.first.at - clock.elapsed());
      }
      _timers.remove(due.first);
      due.first.callback();
    }
    if (end > clock.elapsed()) clock.advance(end - clock.elapsed());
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
