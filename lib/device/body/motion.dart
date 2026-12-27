import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';

/// What the motion chip remembers, over fc_native. iOS keeps a week of what the
/// phone was doing. Android keeps no history, and counts steps only for those
/// who listen.
final class DeviceMotion implements Motion {
  const DeviceMotion({
    required this._device,
    required this._abilities,
    this._clock = const SystemClock(),
  });

  final native.NativeDevice _device;
  final Set<PhoneAbility> _abilities;
  final Clock _clock;

  /// More than a week can hold.
  static const _all = 100000;

  @override
  Future<List<MotionSpan>> activities(Period period, {int limit = 200}) =>
      _run('read what the phone was doing', () async {
        if (limit <= 0 || !period.end.isAfter(period.start)) return [];
        final found = await _device.motionHistory(
          from: period.start,
          to: period.end,
          limit: _all,
        );
        final spans = <MotionSpan>[];
        final ordered = [...found]
          ..sort((a, b) => a.startMillis.compareTo(b.startMillis));
        for (final item in ordered) {
          final kind = _kind(item);
          if (kind == null || item.endMillis <= item.startMillis) continue;
          final span = Period(_time(item.startMillis), _time(item.endMillis));
          final last = spans.lastOrNull;
          // The system reports the same thing again when it grows more sure.
          if (last != null &&
              last.kind == kind &&
              !span.start.isAfter(last.period.end)) {
            spans.last = MotionSpan(
              Period(
                last.period.start,
                span.end.isAfter(last.period.end) ? span.end : last.period.end,
              ),
              kind,
            );
          } else {
            spans.add(MotionSpan(span, kind));
          }
        }
        return spans.length <= limit
            ? spans
            : spans.sublist(spans.length - limit);
      });

  @override
  Future<int?> steps(Period period) => _run('count the steps', () async {
    final now = _clock.now();
    final end = period.end.isAfter(now) ? now.toLocal() : period.end;
    if (!end.isAfter(period.start)) return null;
    final count = await _device.steps(from: period.start, to: end);
    return count.steps;
  });

  Future<T> _run<T>(String what, Future<T> Function() call) => guard(what, () {
    requireAbility(_abilities, PhoneAbility.motion);
    return call();
  });

  static DateTime _time(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis);

  /// A phone on a bike is also said to be still, so what moves counts first.
  static MotionKind? _kind(native.MotionPeriod period) {
    const order = [
      (native.MotionKind.driving, MotionKind.driving),
      (native.MotionKind.cycling, MotionKind.cycling),
      (native.MotionKind.running, MotionKind.running),
      (native.MotionKind.walking, MotionKind.walking),
      (native.MotionKind.still, MotionKind.still),
    ];
    for (final (theirs, ours) in order) {
      if (period.kinds.contains(theirs)) return ours;
    }
    return null;
  }
}
