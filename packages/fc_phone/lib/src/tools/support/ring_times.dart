import 'package:fc_core/fc_core.dart';

import '../../phone/clock_app.dart';
import 'arguments.dart';
import 'schema.dart';
import 'tool_error.dart';

/// When something of the phone happens by itself, as the arguments `at`, `time`
/// and `weekdays` of a tool.
typedef RingTime = ({DateTime? at, ClockTime? time, Set<int> weekdays});

const List<String> _days = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

JsonMap weekdaysSchema(String description) => array(choice(_days), description);

/// Exactly one of `at` and `time`. [now] is before all of it.
RingTime ringTimeOf(Arguments args, DateTime now) {
  final at = args.moment('at');
  final time = args.text('time', max: 8);
  if ((at == null) == (time == null)) {
    throw const PhoneToolError('Give either "at" or "time".');
  }
  final names = args.texts('weekdays', max: 7, maxLength: 9) ?? const [];
  final weekdays = <int>{};
  for (final name in names) {
    final short = name.toLowerCase();
    final day = short.length < 3 ? -1 : _days.indexOf(short.substring(0, 3));
    if (day < 0) {
      throw PhoneToolError('"$name" is not a day. Use ${_days.join(', ')}.');
    }
    weekdays.add(day + 1);
  }
  if (time != null) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time);
    final hour = int.tryParse(match?[1] ?? '') ?? 99;
    final minute = int.tryParse(match?[2] ?? '') ?? 99;
    if (hour > 23 || minute > 59) {
      throw const PhoneToolError('"time" must be HH:MM, such as 07:30.');
    }
    return (at: null, time: ClockTime(hour, minute), weekdays: weekdays);
  }
  if (weekdays.isNotEmpty) {
    throw const PhoneToolError('"weekdays" go with "time", not "at".');
  }
  if (at!.isDate) throw const PhoneToolError('"at" needs a time of day.');
  if (!at.instant.isAfter(now)) {
    throw PhoneToolError(
      '"at" is over: it is ${args.zone.text(now)} now. Give a later time.',
    );
  }
  if (at.instant.difference(now) > const Duration(days: 366)) {
    throw const PhoneToolError('"at" must be within the next year.');
  }
  return (at: at.instant, time: null, weekdays: const {});
}

/// `07:05`, as a model writes it.
String clockText(ClockTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';

List<String> dayNames(Set<int> weekdays) => [
  for (var day = 1; day <= 7; day++)
    if (weekdays.contains(day)) _days[day - 1],
];
