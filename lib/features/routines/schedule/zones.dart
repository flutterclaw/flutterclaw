import 'package:fc_runtime/fc_runtime.dart' show findZone;
import 'package:timezone/timezone.dart' as tz;

/// Which clock a time is read from.
abstract class RoutineZone {
  const RoutineZone();

  /// The clock of this phone.
  static const RoutineZone phone = _PhoneZone();

  /// The zone with the IANA name [name], or null when this phone does not know
  /// it.
  static RoutineZone? named(String name) {
    final location = findZone(name);
    return location == null ? null : _NamedZone(location);
  }

  /// A clock that is ahead of UTC by [offset] all year. For one whose place is
  /// not known.
  const factory RoutineZone.fixed(Duration offset) = _FixedZone;

  /// How far the clocks there are ahead of UTC at [instant].
  Duration offsetAt(DateTime instant);

  /// What a clock there shows at [instant], as a UTC value whose fields are the
  /// local ones.
  DateTime wallClock(DateTime instant) {
    final utc = instant.toUtc();
    return utc.add(offsetAt(utc));
  }

  /// When a clock there shows [wall], whose fields are read as local ones.
  ///
  /// Two instants when the time comes twice, and none when the clocks skip it.
  List<DateTime> instantsOf(DateTime wall) {
    final (:before, :after) = _offsetsAround(wall);
    final early = wall.subtract(before);
    final late = wall.subtract(after);
    return [
      if (offsetAt(early) == before) early,
      if (before != after && offsetAt(late) == after) late,
    ];
  }

  /// The first instant at which the clocks have moved past [wall], which they
  /// skip.
  DateTime gapEnd(DateTime wall) {
    final (:before, :after) = _offsetsAround(wall);
    var low = wall.subtract(after > before ? after : before);
    var high = low.add(const Duration(days: 1));
    while (high.difference(low) > const Duration(seconds: 1)) {
      final middle = low.add(high.difference(low) ~/ 2);
      if (offsetAt(middle) == after) {
        high = middle;
      } else {
        low = middle;
      }
    }
    return DateTime.fromMillisecondsSinceEpoch(
      (high.millisecondsSinceEpoch ~/ 1000) * 1000,
      isUtc: true,
    );
  }

  ({Duration before, Duration after}) _offsetsAround(DateTime wall) => (
    before: offsetAt(wall.subtract(const Duration(days: 1))),
    after: offsetAt(wall.add(const Duration(days: 1))),
  );

  /// The instant of [wall]: the first one when the time comes twice, and the
  /// end of the gap when the clocks skip it.
  DateTime instantOf(DateTime wall) =>
      instantsOf(wall).firstOrNull ?? gapEnd(wall);
}

final class _PhoneZone extends RoutineZone {
  const _PhoneZone();

  @override
  Duration offsetAt(DateTime instant) => instant.toLocal().timeZoneOffset;
}

final class _FixedZone extends RoutineZone {
  const _FixedZone(this._offset);

  final Duration _offset;

  @override
  Duration offsetAt(DateTime instant) => _offset;
}

final class _NamedZone extends RoutineZone {
  const _NamedZone(this._location);

  final tz.Location _location;

  @override
  Duration offsetAt(DateTime instant) =>
      _location.timeZone(instant.millisecondsSinceEpoch).offset;
}
