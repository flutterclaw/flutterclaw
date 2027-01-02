import 'package:meta/meta.dart';
import 'package:timezone/data/latest_all.dart' as data;
import 'package:timezone/timezone.dart' as tz;

import 'system_zones.dart';

/// Release of the IANA database in the `timezone` package.
@visibleForTesting
const String bundledZones = '2026e';

/// The zones of the system, if they are newer than [bundledZones]. An old phone
/// may have rules that are years behind.
final SystemZones? _system = switch (SystemZones.find()) {
  final system? when system.version.compareTo(bundledZones) > 0 => system,
  _ => null,
};
final Map<String, tz.Location> _fromSystem = {};

/// The rules of the time zone [name], or null when there is no such zone.
///
/// They come from the system or from the app, whichever is newer. The names the
/// app has include the old ones some phones still report, such as
/// `Asia/Calcutta`.
///
/// The database of the package is process-wide and read-only once loaded. It is
/// loaded by the first call that needs it, because parsing it takes noticeable
/// time and many phones never do.
tz.Location? findZone(String name) {
  if (_fromSystem[name] case final zone?) return zone;
  if (_system?.read(name) case final zone?) return _fromSystem[name] = zone;
  if (!tz.timeZoneDatabase.isInitialized) data.initializeTimeZones();
  return tz.timeZoneDatabase.locations[name];
}

/// The zone [name], or UTC when it is null or unknown.
tz.Location zoneOrUtc(String? name) =>
    (name == null || name == 'UTC' ? null : findZone(name)) ?? tz.UTC;

/// Wall-clock time of [instant] in [zone], as a UTC value whose fields are the
/// local ones.
DateTime wallClock(DateTime instant, tz.Location zone) =>
    DateTime.fromMillisecondsSinceEpoch(
      zone.translate(instant.millisecondsSinceEpoch),
      isUtc: true,
    );

/// [instant] as a clock in [zone] shows it, with the distance to UTC:
/// `2027-01-05T08:00:00+01:00`.
String isoClock(DateTime instant, tz.Location zone) {
  final wall = wallClock(instant, zone);
  final ahead =
      (wall.millisecondsSinceEpoch - instant.millisecondsSinceEpoch) ~/
      Duration.millisecondsPerMinute;
  String two(int value) => value.toString().padLeft(2, '0');
  return '${wall.toIso8601String().substring(0, 19)}${ahead < 0 ? '-' : '+'}'
      '${two(ahead.abs() ~/ 60)}:${two(ahead.abs() % 60)}';
}

/// The moment at which a clock in [zone] shows the fields of [local], whatever
/// zone that is in. The reverse of [wallClock].
DateTime momentOf(DateTime local, tz.Location zone) => tz.TZDateTime(
  zone,
  local.year,
  local.month,
  local.day,
  local.hour,
  local.minute,
  local.second,
).toUtc();

/// The calendar day of [instant] on a phone in the zone [zoneName], such as
/// `2026-12-26`. The key of the usage statistics.
String localDay(DateTime instant, String? zoneName) =>
    wallClock(instant, zoneOrUtc(zoneName)).toIso8601String().substring(0, 10);
