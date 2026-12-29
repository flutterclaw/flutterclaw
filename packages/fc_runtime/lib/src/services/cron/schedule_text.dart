import 'package:fc_core/fc_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../api/cron.dart';
import '../../kernel/refuse.dart';
import '../../kernel/zones.dart';
import 'trigger_text.dart';

/// Reads a schedule the way people and models write it, with the forms Hermes
/// accepts:
///
/// | Text | Meaning |
/// |---|---|
/// | `30m`, `every 2h` | again and again |
/// | `in 30m`, `2027-03-09T14:00` | once |
/// | `every monday 9am`, `weekdays at 18:30`, `every day at noon` | by the clock |
/// | `0 9 * * 1-5`, `@daily` | cron |
/// | `manual` | only when somebody starts it |
///
/// A time without an offset is one in [timeZone], or in [phoneZone] when that
/// is null.
CronSchedule parseScheduleText(
  String text, {
  required DateTime now,
  String? timeZone,
  String? phoneZone,
}) {
  final trimmed = text.trim();
  final lower = trimmed.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (lower == 'manual') return const RunByHand();
  final isEvery = lower.startsWith('every ');
  final rest = isEvery ? lower.substring(6) : lower;

  final cron = _daysAndTime(rest);
  if (cron != null) return RunOnCron(cron, timeZone: timeZone);
  if (lower.startsWith('in ')) {
    final duration = parseDuration(lower.substring(3));
    if (duration != null) return RunOnce(now.toUtc().add(duration));
  }
  final interval = parseDuration(rest);
  if (interval != null) return RunEvery(interval);
  if (lower.startsWith('@') || lower.split(' ').length == 5) {
    return RunOnCron(lower, timeZone: timeZone);
  }
  final date = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):?(\d{2}))?',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (date != null) {
    final at = DateTime.tryParse(trimmed);
    // The parser takes the 45th of a month for a day of the next one, and the
    // 25th hour for one of the next day.
    final [year, month, day, hour, minute] = [
      for (var i = 1; i < 6; i++) int.parse(date[i] ?? '0'),
    ];
    if (at != null &&
        month <= 12 &&
        day >= 1 &&
        DateTime.utc(year, month, day).day == day &&
        hour <= 23 &&
        minute <= 59) {
      return RunOnce(
        at.isUtc ? at : _inZone(at, zoneOrUtc(timeZone ?? phoneZone)),
      );
    }
  }
  throw invalid(
    'schedule',
    'Cannot read the schedule "$trimmed". Use an interval ("30m", "every 2h"), '
        'a delay ("in 30m"), days and a time ("every monday 9am", "weekdays at '
        '18:30"), a cron expression ("0 9 * * 1-5"), a date '
        '("2027-03-09T14:00") or "manual".',
  );
}

/// `30m`, `2h`, `1h30m`, `1 day`, `90 minutes`; at least one minute.
Duration? parseDuration(String text) {
  final compact = text.trim().toLowerCase().replaceAll(' ', '');
  if (!RegExp(
    r'^(?:\d{1,5}(?:minutes?|mins?|m|hours?|hrs?|h|days?|d|weeks?|w))+$',
  ).hasMatch(compact)) {
    // "every hour", "every day" without a time.
    return switch (compact) {
      'minute' => const Duration(minutes: 1),
      'hour' => const Duration(hours: 1),
      'day' => const Duration(days: 1),
      'week' => const Duration(days: 7),
      _ => null,
    };
  }
  var total = Duration.zero;
  for (final match in RegExp(r'(\d+)([a-z])').allMatches(compact)) {
    final count = int.parse(match[1]!);
    total += switch (match[2]) {
      'm' => Duration(minutes: count),
      'h' => Duration(hours: count),
      'd' => Duration(days: count),
      _ => Duration(days: 7 * count),
    };
  }
  return total < const Duration(minutes: 1) ? null : total;
}

/// Wall-clock time [local] in [zone] as an instant. A time that a change of the
/// clocks leaves out moves to the time after it.
DateTime _inZone(DateTime local, tz.Location zone) => tz.TZDateTime(
  zone,
  local.year,
  local.month,
  local.day,
  local.hour,
  local.minute,
  local.second,
).toUtc();

/// `monday 9am`, `weekdays at 18:30`, `day at noon` as a cron expression.
String? _daysAndTime(String text) {
  final match = RegExp(
    '^((?:$_dayWord)(?:(?:,| and |, and |, )(?:$_dayWord))*)'
    r'(?: at)? (noon|midnight|(\d{1,2})(?::(\d{2}))? ?(am|pm)?)$',
  ).firstMatch(text);
  if (match == null) return null;
  final int hour;
  final int minute;
  switch (match[2]) {
    case 'noon':
      (hour, minute) = (12, 0);
    case 'midnight':
      (hour, minute) = (0, 0);
    default:
      final written = int.parse(match[3]!);
      final half = match[5];
      // A bare "9" could be the start of anything, such as a date.
      if (half == null && match[4] == null) return null;
      if (half != null && (written < 1 || written > 12)) return null;
      hour = switch (half) {
        'am' => written % 12,
        'pm' => written % 12 + 12,
        _ => written,
      };
      minute = int.parse(match[4] ?? '0');
  }
  if (hour > 23 || minute > 59) return null;
  final days = <String>{
    for (final word in RegExp(_dayWord).allMatches(match[1]!))
      switch (word[0]!) {
        'day' || 'daily' => '*',
        'weekdays' || 'weekday' => '1-5',
        'weekends' || 'weekend' => '0,6',
        final name => '${_days.indexOf(name.substring(0, 3))}',
      },
  };
  final field = days.contains('*') ? '*' : days.join(',');
  return '$minute $hour * * $field';
}

const List<String> _days = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];

const String _dayWord =
    'daily|day|weekdays?|weekends?|sun(?:days?)?|mon(?:days?)?'
    '|tue(?:s(?:days?)?)?|wed(?:nesdays?)?|thu(?:rs(?:days?)?)?'
    '|fri(?:days?)?|sat(?:urdays?)?';

/// A short description, such as `Every 2 h` or
/// `0 9 * * 1-5 (Europe/Madrid)`.
String describeSchedule(
  CronSchedule schedule,
  Phrases say, {
  String? phoneZone,
  String? Function(String jobId)? nameOf,
}) => switch (schedule) {
  RunOnce(:final at) => say('Once: {time}', {
    'time': say.moment(wallClock(at, zoneOrUtc(phoneZone))),
  }),
  RunEvery(:final interval) => say('Every {length}', {
    'length': say.length(interval),
  }),
  RunOnCron(:final expression, :final timeZone?) => '$expression ($timeZone)',
  RunOnCron(:final expression) => expression,
  RunWhen(:final trigger) => describeTrigger(trigger, say, nameOf: nameOf),
  RunByHand() => say('Only when somebody starts it'),
};
