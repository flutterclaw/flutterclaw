const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

const List<String> _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

final RegExp _date = RegExp(
  r'(\d{1,2})[\s-]+([A-Za-z]{3})[a-z]*[\s-]+(\d{2,4})\s+'
  r'(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(?:([+-])(\d{2}):?(\d{2})|([A-Za-z]+))?',
);

/// Hours the old names of American zones are behind UTC (RFC 5322, 4.3).
const Map<String, int> _oldZones = {
  'EDT': -4, 'EST': -5, 'CDT': -5, 'CST': -6, //
  'MDT': -6, 'MST': -7, 'PDT': -7, 'PST': -8,
};

/// Reads the date of a message, in UTC. Null when it is not one.
DateTime? parseMailDate(String text) {
  final match = _date.firstMatch(text);
  if (match == null) return null;
  final month = _months.indexWhere(
    (name) => name.toLowerCase() == match[2]!.toLowerCase(),
  );
  if (month < 0) return null;
  var year = int.parse(match[3]!);
  if (year < 50) year += 2000;
  if (year < 1000) year += 1900;
  final minutes = int.parse(match[8] ?? '0') * 60 + int.parse(match[9] ?? '0');
  final ahead = switch (match[7]) {
    '+' => minutes,
    '-' => -minutes,
    _ => (_oldZones[match[10]?.toUpperCase()] ?? 0) * 60,
  };
  return DateTime.utc(
    year,
    month + 1,
    int.parse(match[1]!),
    int.parse(match[4]!),
    int.parse(match[5]!),
    int.parse(match[6] ?? '0'),
  ).subtract(Duration(minutes: ahead));
}

String _two(int number) => '$number'.padLeft(2, '0');

/// [date] for the header of a message, in UTC: the zone of the sender is
/// nobody's business.
String formatMailDate(DateTime date) {
  final utc = date.toUtc();
  return '${_days[utc.weekday - 1]}, ${_two(utc.day)} '
      '${_months[utc.month - 1]} ${utc.year} '
      '${_two(utc.hour)}:${_two(utc.minute)}:${_two(utc.second)} +0000';
}

/// The day of [date] in a search, such as `4-Jan-2027`.
String formatSearchDay(DateTime date) =>
    '${date.day}-${_months[date.month - 1]}-${date.year}';
