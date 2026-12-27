import 'package:timezone/timezone.dart' as tz;

import '../../kernel/zones.dart';

/// A cron expression with five fields: minute, hour, day of month, month and
/// day of week.
///
/// Understands `*`, lists, ranges, steps, names (`jan`, `mon`), 7 for Sunday
/// and the short forms `@hourly`, `@daily`, `@weekly`, `@monthly` and
/// `@yearly`. When both days are restricted, one of them matching is enough:
/// `0 9 13 * 5` runs on the 13th **or** on Fridays, as in every cron.
final class CronExpression {
  CronExpression._({
    required this._minutes,
    required this._hours,
    required this._days,
    required this._months,
    required this._weekdays,
    required this._isDayFree,
    required this._isWeekdayFree,
    required this._isHourFree,
  });

  /// Throws a [FormatException] whose message is meant for people.
  factory CronExpression.parse(String text) {
    final trimmed = text.trim().toLowerCase();
    final fields = (_aliases[trimmed] ?? trimmed).split(RegExp(r'\s+'));
    if (trimmed.startsWith('@') && !_aliases.containsKey(trimmed)) {
      throw FormatException('"$text" is not a known short form.');
    }
    if (fields.length != 5) {
      throw FormatException(
        'A cron expression has 5 fields (minute, hour, day, month, weekday), '
        'not ${fields.length}.',
      );
    }
    final weekdays = _parse(fields[4], 'weekday', 0, 7, _weekdayNames);
    return CronExpression._(
      minutes: _parse(fields[0], 'minute', 0, 59),
      hours: _parse(fields[1], 'hour', 0, 23),
      days: _parse(fields[2], 'day', 1, 31),
      months: _parse(fields[3], 'month', 1, 12, _monthNames),
      weekdays: {for (final day in weekdays) day % 7},
      isDayFree: _isFree(fields[2]),
      isWeekdayFree: _isFree(fields[4]),
      isHourFree: _isFree(fields[1]),
    );
  }

  final List<int> _minutes;
  final List<int> _hours;
  final List<int> _days;
  final List<int> _months;

  /// 0 is Sunday.
  final Set<int> _weekdays;
  final bool _isDayFree;
  final bool _isWeekdayFree;
  final bool _isHourFree;

  /// The first time after [after] that matches in [zone], or null when there
  /// is none: `0 0 30 2 *` waits for a 30th of February.
  ///
  /// When clocks go forward, a fixed time that is left out runs as soon as the
  /// gap is over. When they go back, a fixed time runs once, the first time.
  /// Jobs that run every hour follow the clock as it is: nothing in a gap,
  /// twice in the repeated hour.
  DateTime? nextAfter(DateTime after, tz.Location zone) {
    final local = wallClock(after, zone);
    // Days are counted in UTC, where all of them have 24 hours. One day early,
    // because the end of a gap may belong to a time of the day before.
    var day = DateTime.utc(local.year, local.month, local.day - 1);
    // Every combination of date and weekday comes back within 28 years, but
    // the two never have to match together, so only leap days take long: at
    // most 8 years, around 2100.
    final last = DateTime.utc(local.year + 9);
    while (day.isBefore(last)) {
      if (!_months.contains(day.month)) {
        day = DateTime.utc(day.year, day.month + 1);
        continue;
      }
      if (_matchesDay(day)) {
        final found = _firstOn(day, after.millisecondsSinceEpoch, zone);
        if (found != null) return found;
      }
      day = DateTime.utc(day.year, day.month, day.day + 1);
    }
    return null;
  }

  bool _matchesDay(DateTime day) {
    final matchesDate = _days.contains(day.day);
    final matchesWeekday = _weekdays.contains(day.weekday % 7);
    return _isDayFree || _isWeekdayFree
        ? matchesDate && matchesWeekday
        : matchesDate || matchesWeekday;
  }

  DateTime? _firstOn(DateTime day, int after, tz.Location zone) {
    final start = day.millisecondsSinceEpoch;
    final before = _offset(zone, start - _dayLength);
    final behind = _offset(zone, start + 2 * _dayLength);
    int? first;
    for (final hour in _hours) {
      for (final minute in _minutes) {
        final wall = start + (hour * 60 + minute) * _minuteLength;
        // On an ordinary day the times are in order and the first one is it.
        if (before == behind) {
          if (wall - before > after) return _utc(wall - before);
          continue;
        }
        for (final at in _instants(wall, before, behind, zone)) {
          if (at > after && (first == null || at < first)) first = at;
        }
      }
    }
    return first == null ? null : _utc(first);
  }

  /// When a clock in [zone] shows [wall], around a change of its offset from
  /// [before] to [behind].
  Iterable<int> _instants(
    int wall,
    int before,
    int behind,
    tz.Location zone,
  ) sync* {
    final early = wall - before;
    final late = wall - behind;
    final isEarly = _offset(zone, early) == before;
    final isLate = _offset(zone, late) == behind;
    if (isEarly) yield early;
    if (isLate && (!isEarly || _isHourFree)) yield late;
    if (!isEarly && !isLate && !_isHourFree) {
      yield _transition(zone, late < early ? late : early, behind);
    }
  }

  /// The first instant after [from] at which [zone] has the offset [offset].
  static int _transition(tz.Location zone, int from, int offset) {
    var low = from;
    var high = from + _dayLength;
    while (high - low > 1) {
      final middle = low + (high - low) ~/ 2;
      if (_offset(zone, middle) == offset) {
        high = middle;
      } else {
        low = middle;
      }
    }
    return high;
  }

  static const int _minuteLength = 60 * 1000;
  static const int _dayLength = 24 * 60 * _minuteLength;

  static int _offset(tz.Location zone, int instant) =>
      zone.timeZone(instant).offset.inMilliseconds;

  static DateTime _utc(int instant) =>
      DateTime.fromMillisecondsSinceEpoch(instant, isUtc: true);

  /// Cron looks at the first character, so `*/2` is free as well.
  static bool _isFree(String field) =>
      field.startsWith('*') || field.startsWith('?');

  static List<int> _parse(
    String field,
    String name,
    int low,
    int high, [
    List<String> names = const [],
  ]) {
    Never fail() =>
        throw FormatException('"$field" is not valid for the $name.');

    int number(String text) {
      // "mon" and "monday" alike.
      final index = text.length < 3
          ? -1
          : names.indexWhere((name) => name.startsWith(text));
      if (index >= 0) return index;
      if (!RegExp(r'^\d{1,2}$').hasMatch(text)) fail();
      final value = int.parse(text);
      if (value < low || value > high) fail();
      return value;
    }

    final values = <int>{};
    for (final part in field.split(',')) {
      final [range, ...steps] = part.split('/');
      if (steps.length > 1) fail();
      final step = steps.isEmpty ? 1 : int.tryParse(steps.single) ?? 0;
      if (step < 1 || step > high) fail();
      final int from;
      final int to;
      if (range == '*' || range == '?') {
        from = low;
        // For weekdays, 7 is Sunday again.
        to = name == 'weekday' ? 6 : high;
      } else {
        final ends = range.split('-');
        if (ends.length > 2) fail();
        from = number(ends.first);
        final end = ends.length == 2
            ? number(ends.last)
            : steps.isEmpty
            ? from
            : (name == 'weekday' ? 6 : high);
        // "sat-sun" ends with the Sunday after.
        to = name == 'weekday' && end == 0 && from > 0 ? 7 : end;
        if (to < from) fail();
      }
      for (var value = from; value <= to; value += step) {
        values.add(value);
      }
    }
    return values.toList()..sort();
  }

  static const Map<String, String> _aliases = {
    '@yearly': '0 0 1 1 *',
    '@annually': '0 0 1 1 *',
    '@monthly': '0 0 1 * *',
    '@weekly': '0 0 * * 0',
    '@daily': '0 0 * * *',
    '@midnight': '0 0 * * *',
    '@hourly': '0 * * * *',
  };

  static const List<String> _weekdayNames = [
    'sunday',
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
  ];

  static const List<String> _monthNames = [
    '',
    'january',
    'february',
    'march',
    'april',
    'may',
    'june',
    'july',
    'august',
    'september',
    'october',
    'november',
    'december',
  ];
}
