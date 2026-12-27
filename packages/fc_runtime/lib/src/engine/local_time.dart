import '../kernel/kernel.dart';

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
String localDay(DateTime moment) {
  final local = moment.toLocal();
  return '${local.year}-${_two(local.month)}-${_two(local.day)}';
}

String _dayName(DateTime local) =>
    '${_days[local.weekday - 1]}, ${_months[local.month - 1]} '
    '${local.day}, ${local.year}';

String _offset(DateTime local) {
  final minutes = local.timeZoneOffset.inMinutes;
  final sign = minutes < 0 ? '-' : '+';
  return 'UTC$sign${_two(minutes.abs() ~/ 60)}:${_two(minutes.abs() % 60)}';
}

String _zone(Kernel kernel, DateTime local) =>
    [?kernel.host.status.timeZone, _offset(local)].join(', ');

/// Day precision, for the system prompt: a clock time there would make every
/// session's prompt different.
String dayLine(Kernel kernel) {
  final local = kernel.now.toLocal();
  return '${_dayName(local)} (${_zone(kernel, local)})';
}

/// Day and time, for a single message.
String timeLine(Kernel kernel, DateTime moment) {
  final local = moment.toLocal();
  return '${_dayName(local)}, ${_two(local.hour)}:${_two(local.minute)} '
      '(${_zone(kernel, local)})';
}
