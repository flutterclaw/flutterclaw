import 'package:fc_core/fc_core.dart';

/// The real time, moved by [offset]. Timers do not notice, as after a sleep of
/// the phone.
final class ShiftedClock implements Clock {
  static const Clock _real = SystemClock();
  Duration offset = Duration.zero;

  @override
  DateTime now() => _real.now().add(offset);

  @override
  Duration elapsed() => _real.elapsed() + offset;
}
