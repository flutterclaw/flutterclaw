import 'package:timezone/data/latest_all.dart' as data;
import 'package:timezone/timezone.dart' as tz;

/// The rules of the time zone [name], or null when there is no such zone.
///
/// The database of the package is process-wide and read-only once loaded. It is
/// loaded by the first call, because parsing it takes noticeable time and many
/// phones never need it. It includes the old names some phones still report,
/// such as `Asia/Calcutta`.
tz.Location? findZone(String name) {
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

/// The calendar day of [instant] on a phone in the zone [zoneName], such as
/// `2026-12-26`. The key of the usage statistics.
String localDay(DateTime instant, String? zoneName) =>
    wallClock(instant, zoneOrUtc(zoneName)).toIso8601String().substring(0, 10);
