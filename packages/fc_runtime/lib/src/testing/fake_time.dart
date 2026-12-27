import 'dart:async';

import 'package:fc_core/fc_core.dart';

/// A zone in which time only passes when a test says so, and which knows every
/// timer. An hour takes a moment, and what woke the process in it is counted.
///
/// ```dart
/// final time = FakeTime();
/// final phone = await time.run(() => TestRuntime.open(clock: time.clock));
/// await time.elapse(const Duration(hours: 1));
/// expect(time.wakes, isEmpty);
/// ```
///
/// Sockets, files and isolates go on working as ever. Timers shorter than
/// [_shortest] are real, because tests use them to let such work through.
final class FakeTime {
  FakeTime([DateTime? start]) : clock = ManualClock(start);

  static const Duration _shortest = Duration(milliseconds: 10);

  /// Give it to everything that asks for the time.
  final ManualClock clock;

  final Zone _outside = Zone.current;
  final Set<_FakeTimer> _timers = {};
  final List<TimerWake> _wakes = [];

  /// The timers that fired, in order.
  List<TimerWake> get wakes => List.unmodifiable(_wakes);

  /// Where the timers were set that are still running.
  List<String> get running => [for (final timer in _timers) timer.origin];

  /// Runs [body], and everything it starts, in this time.
  R run<R>(R Function() body) => _outside.run(
    () => runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            duration < _shortest
            ? parent.createTimer(zone, duration, callback)
            : _add(duration, (_) => callback(), isPeriodic: false),
        createPeriodicTimer: (self, parent, zone, period, callback) =>
            _add(period, callback, isPeriodic: true),
      ),
    ),
  );

  Timer _add(
    Duration duration,
    void Function(Timer timer) callback, {
    required bool isPeriodic,
  }) {
    final timer = _FakeTimer(
      this,
      callback,
      due: clock.elapsed() + duration,
      period: isPeriodic ? duration : null,
      origin: _originOf(StackTrace.current),
    );
    _timers.add(timer);
    return timer;
  }

  /// Lets [duration] pass, and with it every timer that is due. What a timer
  /// sets off, including packets to this same machine, has [quiet] of real time
  /// to happen before the next one fires.
  Future<void> elapse(
    Duration duration, {
    Duration quiet = const Duration(milliseconds: 4),
  }) async {
    final end = clock.elapsed() + duration;
    while (true) {
      await settle(quiet);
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
      _wakes.add(TimerWake(clock.elapsed(), next.origin));
      next._fire();
    }
    if (end > clock.elapsed()) clock.advance(end - clock.elapsed());
  }

  /// Lets everything happen that does not wait for a timer.
  Future<void> settle([Duration quiet = const Duration(milliseconds: 4)]) =>
      _outside.run(() async {
        for (var i = 0; i < 3; i++) {
          await Future<void>.delayed(quiet ~/ 3);
        }
      });

  /// Forgets [wakes].
  void forget() => _wakes.clear();

  /// The nearest place in one of our packages, or in `dart:io` when it was not
  /// one of ours.
  static String _originOf(StackTrace stack) {
    final lines = '$stack'
        .split('\n')
        .where((line) => !line.contains('testing/fake_time.dart'));
    String? inOurs(Iterable<String> lines) => lines
        .map(RegExp(r'package:fc_\w+/(?:src/)?(\S+?\.dart:\d+)').firstMatch)
        .nonNulls
        .firstOrNull
        ?.group(1);
    final ours = inOurs(lines);
    final system = lines
        .map(RegExp(r'#\d+\s+(\S.*) \(dart:(_http|io)').firstMatch)
        .nonNulls
        .firstOrNull
        ?.group(1);
    return switch ((ours, system)) {
      (final ours?, null) => ours,
      (final ours?, final system?) => '$ours $system',
      (null, final system?) => system,
      _ => lines.join('\n'),
    };
  }
}

/// A timer of a [FakeTime] that fired.
final class TimerWake {
  const TimerWake(this.at, this.origin);

  /// Since the time began.
  final Duration at;

  /// Where it was set, as `file:line`.
  final String origin;

  @override
  String toString() => '$at $origin';
}

final class _FakeTimer implements Timer {
  _FakeTimer(
    this._time,
    this._callback, {
    required this.due,
    required this.period,
    required this.origin,
  });

  final FakeTime _time;
  final void Function(Timer timer) _callback;
  final Duration? period;
  final String origin;
  Duration due;

  void _fire() {
    tick++;
    if (period case final period?) {
      due += period;
    } else {
      _time._timers.remove(this);
    }
    _callback(this);
  }

  @override
  void cancel() => _time._timers.remove(this);

  @override
  bool get isActive => _time._timers.contains(this);

  @override
  int tick = 0;
}
