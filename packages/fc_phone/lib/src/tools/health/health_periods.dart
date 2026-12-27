import 'package:fc_hermes/fc_hermes.dart' show HealthInterval;

import '../../phone/body.dart';
import '../support/local_zone.dart';

/// [start] to [end] cut at the hours, days, weeks (from Monday) or months of
/// local time. The first and the last period can be shorter.
///
/// A day with a summer time change has 23 or 25 hours.
List<Period> periodsOf(
  DateTime start,
  DateTime end,
  HealthInterval interval,
  LocalZone zone,
) {
  final periods = <Period>[];
  var from = start;
  while (from.isBefore(end)) {
    final wall = zone.wallAt(from);
    var next = switch (interval) {
      // By elapsed time, so that the hour that happens twice is there twice.
      HealthInterval.hour => zone.dateTime(
        from.add(
          const Duration(hours: 1) -
              Duration(
                minutes: wall.minute,
                seconds: wall.second,
                milliseconds: wall.millisecond,
                microseconds: wall.microsecond,
              ),
        ),
      ),
      HealthInterval.day => zone.instant(wall.year, wall.month, wall.day + 1),
      HealthInterval.week => zone.instant(
        wall.year,
        wall.month,
        wall.day + 8 - wall.weekday,
      ),
      HealthInterval.month => zone.instant(wall.year, wall.month + 1, 1),
    };
    if (!next.isAfter(from)) next = from.add(const Duration(hours: 1));
    if (next.isAfter(end)) next = end;
    periods.add(Period(from, next));
    from = next;
  }
  return periods;
}
