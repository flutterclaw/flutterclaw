import 'boot_time.dart';

/// Source of time, injected so that schedulers, leases and backoff can be
/// tested without waiting.
abstract interface class Clock {
  /// Wall-clock time in UTC. It can jump: use it for what is stored or shown.
  DateTime now();

  /// Time since an arbitrary origin. It never goes backwards: use it to
  /// measure durations. It also counts the time the phone was asleep, in which
  /// no `Timer` advances: look at it to find out what is overdue.
  Duration elapsed();
}

/// [Clock] backed by the operating system.
final class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();

  @override
  Duration elapsed() => BootTime.now();
}

/// [Clock] moved by hand, for tests.
final class ManualClock implements Clock {
  ManualClock([DateTime? start])
    : _now = (start ?? DateTime.utc(2027, 1, 4, 9)).toUtc();

  DateTime _now;
  Duration _elapsed = Duration.zero;

  @override
  DateTime now() => _now;

  @override
  Duration elapsed() => _elapsed;

  void advance(Duration duration) {
    _now = _now.add(duration);
    _elapsed += duration;
  }

  /// Moves the wall clock without letting time pass, like a user changing the
  /// date.
  void jumpTo(DateTime moment) => _now = moment.toUtc();
}

/// Hermes stores and sends instants as floating-point epoch seconds.
extension EpochSeconds on DateTime {
  double get epochSeconds => toUtc().microsecondsSinceEpoch / 1000000;
}

/// Converts epoch seconds, as used on the Hermes wire, to UTC.
DateTime dateTimeFromEpochSeconds(num seconds) =>
    DateTime.fromMicrosecondsSinceEpoch(
      (seconds * 1000000).round(),
      isUtc: true,
    );
