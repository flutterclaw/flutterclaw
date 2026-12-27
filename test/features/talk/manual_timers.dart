import 'dart:async';

/// Timers of a time that only a test moves.
final class ManualTimers {
  final List<_ManualTimer> _all = [];
  Duration _now = Duration.zero;

  Timer call(Duration duration, void Function() onTime) {
    final timer = _ManualTimer(_now + duration, onTime);
    _all.add(timer);
    return timer;
  }

  int get active => _all.where((timer) => timer.isActive).length;

  void advance(Duration duration) {
    final end = _now + duration;
    while (true) {
      final due = _all.where((t) => t.isActive && t.at <= end).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      _now = due.first.at;
      due.first.fire();
    }
    _now = end;
  }
}

final class _ManualTimer implements Timer {
  _ManualTimer(this.at, this._onTime);

  final Duration at;
  final void Function() _onTime;

  @override
  bool isActive = true;

  @override
  int get tick => isActive ? 0 : 1;

  @override
  void cancel() => isActive = false;

  void fire() {
    isActive = false;
    _onTime();
  }
}
