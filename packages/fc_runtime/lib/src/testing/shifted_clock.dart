import 'package:fc_core/fc_core.dart';

/// The real time, moved by [offset]. Timers do not notice, as after a sleep of
/// the phone.
final class ShiftedClock implements Clock {
  static const Clock _real = SystemClock();
  Duration offset = Duration.zero;

  @override
  DateTime now() => _real.now().add(offset);

  /// The computer that runs the test may have been started a minute ago. No time
  /// since then is below zero, however far back [offset] goes.
  static const Duration _wasOn = Duration(days: 365);

  @override
  Duration elapsed() => _wasOn + _real.elapsed() + offset;
}
