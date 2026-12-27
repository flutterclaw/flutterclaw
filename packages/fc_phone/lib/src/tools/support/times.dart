import 'local_zone.dart';
import 'tool_error.dart';

/// A time as a model writes it.
final class Moment {
  const Moment(this.instant, {required this.isDate});

  final DateTime instant;

  /// Only a date was given; [instant] is its first moment.
  final bool isDate;
}

final RegExp _iso = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})'
  r'(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:[.,]\d+)?)?'
  r' ?(Z|z|[+-]\d{2}(?::?\d{2})?)?)?$',
);

/// Reads an ISO 8601 date or date and time. Without an offset it is local time.
/// `24:00` is the first moment of the next day.
Moment parseMoment(String text, LocalZone zone, {required String name}) {
  PhoneToolError refuse() => PhoneToolError(
    '"$name" is not a date or time. Write it like 2027-03-14 or '
    '2027-03-14T15:30, with an offset such as +01:00 only for another zone '
    'than the phone\'s.',
  );
  final match = _iso.firstMatch(text.trim());
  if (match == null) throw refuse();
  int part(int index) => int.parse(match[index] ?? '0');
  final year = part(1);
  final month = part(2);
  final day = part(3);
  final hour = part(4);
  final minute = part(5);
  final second = part(6);
  final date = DateTime.utc(year, month, day);
  final isEndOfDay = hour == 24 && minute == 0 && second == 0;
  if (year < 1900 ||
      year > 2200 ||
      date.month != month ||
      date.day != day ||
      (hour > 23 && !isEndOfDay) ||
      minute > 59 ||
      second > 59) {
    throw refuse();
  }
  final offset = match[7];
  if (offset == null) {
    return Moment(
      zone.instant(year, month, day, hour, minute, second),
      isDate: match[4] == null,
    );
  }
  var minutes = 0;
  if (offset.toUpperCase() != 'Z') {
    final digits = offset.substring(1).replaceAll(':', '');
    final hours = int.parse(digits.substring(0, 2));
    final rest = digits.length > 2 ? int.parse(digits.substring(2)) : 0;
    if (hours > 18 || rest > 59) throw refuse();
    minutes = (hours * 60 + rest) * (offset.startsWith('-') ? -1 : 1);
  }
  final instant = DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second,
  ).subtract(Duration(minutes: minutes));
  return Moment(zone.dateTime(instant), isDate: false);
}
