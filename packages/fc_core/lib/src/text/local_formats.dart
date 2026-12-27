import 'phrases.dart';

/// Days, times and numbers in the way of a language and of the clock of the phone.
///
/// Every `wall` has in its fields what a clock on the wall shows, whatever zone
/// it says it is in. Implementations can be sent to another isolate.
abstract interface class LocalFormats {
  /// Such as `Tue 5 Jan 2027`.
  String day(DateTime wall);

  /// Such as `10:00`, or `10:00 AM`.
  String time(DateTime wall);

  /// Short, such as `Tue`. Monday is 1.
  String weekday(int day);

  /// Such as `12,300` or `1.5`.
  String number(num value);
}

final class EnglishFormats implements LocalFormats {
  const EnglishFormats();

  @override
  String day(DateTime wall) =>
      '${weekday(wall.weekday)} ${wall.day} ${_months[wall.month - 1]} '
      '${wall.year}';

  @override
  String time(DateTime wall) => '${_two(wall.hour)}:${_two(wall.minute)}';

  @override
  String weekday(int day) => _weekdays[day - 1];

  @override
  String number(num value) {
    final isWhole = value.isFinite && value == value.roundToDouble();
    final text = isWhole ? value.toStringAsFixed(0) : '$value';
    final [whole, ...rest] = text.split('.');
    return [
      whole.replaceAllMapped(_thousands, (match) => '${match[0]},'),
      ...rest,
    ].join('.');
  }

  /// A digit with groups of three after it.
  static final RegExp _thousands = RegExp(r'\d(?=(?:\d{3})+$)');

  static String _two(int number) => '$number'.padLeft(2, '0');

  static const List<String> _weekdays = [
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
  ];

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
}

extension Moments on Phrases {
  /// `Tue 5 Jan 2027, 10:00`.
  String moment(DateTime wall) {
    final say = this;
    return say('{day}, {time}', {
      'day': formats.day(wall),
      'time': formats.time(wall),
    });
  }

  /// Such as `1 h 30 min`.
  String length(Duration length) {
    final say = this;
    final hours = length.inHours % 24;
    final minutes = length.inMinutes % 60;
    final seconds = length.inSeconds % 60;
    return [
      if (length.inDays > 0) say('{count} d', {'count': length.inDays}),
      if (hours > 0) say('{count} h', {'count': hours}),
      if (minutes > 0) say('{count} min', {'count': minutes}),
      if (seconds > 0) say('{count} s', {'count': seconds}),
    ].join(' ');
  }
}
