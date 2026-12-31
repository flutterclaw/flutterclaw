import '../kernel/kernel.dart';
import '../kernel/zones.dart';

const List<String> _days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const List<String> _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _two(int value) => value.toString().padLeft(2, '0');

/// Calendar day where the user is, `2027-01-04`.
String today(Kernel kernel) =>
    localDay(kernel.now, kernel.host.status.timeZone);

String _dayName(DateTime local) =>
    '${_days[local.weekday - 1]}, ${_months[local.month - 1]} '
    '${local.day}, ${local.year}';

DateTime _localOf(Kernel kernel, DateTime moment) =>
    wallClock(moment, zoneOrUtc(kernel.host.status.timeZone));

String _zone(Kernel kernel, DateTime moment, DateTime local) {
  final minutes =
      (local.millisecondsSinceEpoch - moment.millisecondsSinceEpoch) ~/
      Duration.millisecondsPerMinute;
  final sign = minutes < 0 ? '-' : '+';
  final offset =
      'UTC$sign${_two(minutes.abs() ~/ 60)}:${_two(minutes.abs() % 60)}';
  return [?kernel.host.status.timeZone, offset].join(', ');
}

/// Day precision, for the system prompt: a clock time there would make every
/// session's prompt different.
String dayLine(Kernel kernel) {
  final now = kernel.now;
  final local = _localOf(kernel, now);
  return '${_dayName(local)} (${_zone(kernel, now, local)})';
}

/// The week to come, for a model that calculates badly: it would take the wrong
/// day for "on Saturday".
String nextDaysLine(Kernel kernel, DateTime moment) {
  final local = _localOf(kernel, moment);
  String day(int ahead) {
    // Of noon, because a day can have 23 hours.
    final then = DateTime.utc(local.year, local.month, local.day + ahead, 12);
    return '${_days[then.weekday - 1].substring(0, 3)} '
        '${then.year}-${_two(then.month)}-${_two(then.day)}';
  }

  return 'Tomorrow is ${day(1)}. Then '
      '${[for (var ahead = 2; ahead <= 7; ahead++) day(ahead)].join(', ')}.';
}

/// Day and time, for a single message.
String timeLine(Kernel kernel, DateTime moment) {
  final local = _localOf(kernel, moment);
  return '${_dayName(local)}, ${_two(local.hour)}:${_two(local.minute)} '
      '(${_zone(kernel, moment, local)})';
}
