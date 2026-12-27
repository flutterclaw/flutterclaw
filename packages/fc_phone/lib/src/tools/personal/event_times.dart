import '../../phone/personal.dart';
import '../phone_tool.dart';

/// Start and end as `Calendars` wants them: whole days end at the midnight
/// after the last one.
typedef EventTimes = ({DateTime start, DateTime end, bool isAllDay});

/// The times of a new event.
EventTimes newEventTimes(Arguments args, LocalZone zone) {
  final start = args.moment('start');
  if (start == null) throw const PhoneToolError('"start" is missing.');
  final isAllDay = args.flag('all_day') ?? start.isDate;
  final end = args.moment('end');
  if (isAllDay) {
    return _checked((
      start: zone.startOfDay(start.instant),
      end: zone.startOfDay(end?.instant ?? start.instant, 1),
      isAllDay: true,
    ));
  }
  if (start.isDate || (end?.isDate ?? false)) {
    throw const PhoneToolError('Give the time of day as well, or set all_day.');
  }
  return _checked((
    start: start.instant,
    end: end?.instant ?? zone.dateTime(start.instant.add(_oneHour)),
    isAllDay: false,
  ));
}

/// The new times of [event], or null when the arguments leave them alone. An
/// event that is moved keeps its length.
EventTimes? changedEventTimes(
  Arguments args,
  CalendarEvent event,
  LocalZone zone,
) {
  final start = args.moment('start');
  final end = args.moment('end');
  final flag = args.flag('all_day');
  if (start == null && end == null && flag == null) return null;
  final isAllDay =
      flag ??
      (start != null && !start.isDate
          ? false
          : end != null && !end.isDate
          ? false
          : event.isAllDay);
  if (isAllDay) {
    final first = zone.startOfDay(start?.instant ?? event.start);
    final DateTime after;
    if (end != null) {
      after = zone.startOfDay(end.instant, 1);
    } else if (event.isAllDay) {
      // Counted in days, because one of them can have 23 hours.
      final days =
          (zone.wallAt(event.end).difference(zone.wallAt(event.start)).inHours /
                  24)
              .round();
      after = zone.startOfDay(first, days < 1 ? 1 : days);
    } else {
      after = zone.startOfDay(first, 1);
    }
    return _checked((start: first, end: after, isAllDay: true));
  }
  if ((start?.isDate ?? false) ||
      (end?.isDate ?? false) ||
      (event.isAllDay && start == null)) {
    throw const PhoneToolError('Give the time of day as well, or set all_day.');
  }
  final from = start?.instant ?? event.start;
  final length = event.isAllDay ? _oneHour : event.end.difference(event.start);
  return _checked((
    start: from,
    end:
        end?.instant ??
        (start == null ? event.end : zone.dateTime(from.add(length))),
    isAllDay: false,
  ));
}

const Duration _oneHour = Duration(hours: 1);

EventTimes _checked(EventTimes times) {
  if (times.end.isBefore(times.start) ||
      (times.isAllDay && !times.end.isAfter(times.start))) {
    throw const PhoneToolError('The end must not be before the start.');
  }
  return times;
}

const int _mostDays = 366;

/// The time whose events are listed: from `start` to `end`, or some days.
({DateTime from, DateTime to}) listedPeriod(ToolRequest request) {
  final args = request.arguments;
  final zone = request.zone;
  final start = args.moment('start');
  final from = start?.instant ?? zone.dateTime(request.clock.now());
  final end = args.moment('end');
  final days = args.integer('days', min: 1, max: _mostDays) ?? 7;
  final to = end != null
      ? (end.isDate ? zone.startOfDay(end.instant, 1) : end.instant)
      : (start?.isDate ?? false)
      ? zone.startOfDay(from, days)
      : zone.dateTime(from.add(Duration(days: days)));
  if (!to.isAfter(from)) {
    throw const PhoneToolError('The end must be after the start.');
  }
  if (to.difference(from) > const Duration(days: _mostDays + 1)) {
    throw const PhoneToolError('At most one year can be listed at once.');
  }
  return (from: from, to: to);
}

/// How long before an event the phone reminds the user.
Duration? alertOf(Arguments args) {
  final minutes = args.integer('alert_minutes', min: 0, max: 40320);
  return minutes == null ? null : Duration(minutes: minutes);
}
