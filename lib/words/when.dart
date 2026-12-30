import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../app/services/app_services.dart' show nowProvider;
import 'clock.dart';
import 'generated/words.dart';
import 'lists.dart';

/// Points in time as people say them, with the clock the phone uses.
///
///     final when = When.of(context);
///     Text(when.inList(chat.lastActiveAt));
///     Text(words.routinesNext(when.within.full(at)));
///
/// They begin with a capital letter, because most of them stand alone. After a
/// colon or in a sentence, [within] writes them as the language does there.
final class When {
  const When(
    this._words,
    this._now, {
    required this._is24Hours,
    this._isWithin = false,
  });

  static When of(BuildContext context) => When(
    Words.of(context),
    ProviderScope.containerOf(context, listen: false).read(nowProvider)(),
    is24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
  );

  final Words _words;
  final DateTime _now;
  final bool _is24Hours;
  final bool _isWithin;

  /// The same for the middle of a sentence: "yesterday, 14:02".
  When get within => When(_words, _now, is24Hours: _is24Hours, isWithin: true);

  String _begun(String text) => _isWithin ? text : _words.begin(text);

  String get _locale => _words.localeName;

  /// "14:02" or "2:02 PM".
  String time(DateTime at) =>
      clockFormat(_locale, is24Hours: _is24Hours).format(at.toLocal());

  /// The time of what is to come, or null when that shows as the time it is now.
  String? later(DateTime at) =>
      at.isAfter(_now) && time(at) != time(_now) ? time(at) : null;

  /// Short, for the end of a row: "Now", "14:02", "Yesterday", "Mon", "12 Mar",
  /// "12/3/2025".
  String inList(DateTime at) => _begun(_inList(at));

  String _inList(DateTime at) {
    final age = _now.difference(at);
    if (!age.isNegative && age < const Duration(minutes: 1)) {
      return _words.whenNow;
    }
    return switch (_daysAgo(at)) {
      0 => time(at),
      1 => _words.whenYesterday,
      > 1 && < 7 => DateFormat.E(_locale).format(at.toLocal()),
      _ => date(at),
    };
  }

  /// With the time, for something past or to come: "Today, 14:02", "Tomorrow,
  /// 9:00", "Monday, 9:00", "12 Mar, 9:00".
  String full(DateTime at) => _begun(_full(at));

  String _full(DateTime at) {
    final clock = time(at);
    return switch (_daysAgo(at)) {
      0 => _words.whenTodayAt(clock),
      1 => _words.whenYesterdayAt(clock),
      -1 => _words.whenTomorrowAt(clock),
      > -7 && < 7 => _words.whenDayAt(
        DateFormat.EEEE(_locale).format(at.toLocal()),
        clock,
      ),
      _ => _words.whenDayAt(date(at), clock),
    };
  }

  /// With the time, for something to come, in words that nobody has to correct at
  /// midnight: "9:00" within the next 24 hours, then "Monday, 9:00" and "12 Mar,
  /// 9:00".
  String lasting(DateTime at) {
    if (at.isBefore(_now.add(const Duration(days: 1)))) return time(at);
    final day = _daysAgo(at) > -7
        ? DateFormat.EEEE(_locale).format(at.toLocal())
        : date(at);
    return _begun(_words.whenDayAt(day, time(at)));
  }

  /// Without the time: "Today", "Tomorrow", "Monday", "12 Mar".
  String day(DateTime at) => _begun(_day(at));

  String _day(DateTime at) => switch (_daysAgo(at)) {
    0 => _words.whenToday,
    1 => _words.whenYesterday,
    -1 => _words.whenTomorrow,
    > -7 && < 7 => DateFormat.EEEE(_locale).format(at.toLocal()),
    _ => date(at),
  };

  /// A period: "Today, 9:00 – 10:00", "Tomorrow", "Today – Friday". Whole days
  /// have no times.
  String span(DateTime from, DateTime to) => _begun(_span(from, to));

  String _span(DateTime from, DateTime to) {
    final start = from.toLocal();
    final end = to.toLocal();
    bool isMidnight(DateTime at) =>
        at.hour == 0 && at.minute == 0 && at.second == 0;
    if (isMidnight(start) && end.isAfter(start)) {
      // The last minute of a day and the first of the next one mean the same.
      final last = isMidnight(end)
          ? DateTime(end.year, end.month, end.day - 1)
          : end.hour == 23 && end.minute == 59
          ? end
          : null;
      if (last != null) {
        return _daysAgo(start) == _daysAgo(last)
            ? _day(start)
            : _words.whenFromTo(_day(start), _day(last));
      }
    }
    return _words.whenFromTo(
      _full(from),
      _daysAgo(from) == _daysAgo(to) ? time(to) : _full(to),
    );
  }

  /// "12 Mar", with the year unless it is this one.
  String date(DateTime at) {
    final local = at.toLocal();
    return local.year == _now.toLocal().year
        ? DateFormat.MMMd(_locale).format(local)
        : numericDate(_locale).format(local);
  }

  /// Calendar days, not periods of 24 hours. Negative for days to come.
  int _daysAgo(DateTime at) {
    final then = at.toLocal();
    final now = _now.toLocal();
    return DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(then.year, then.month, then.day)).inDays;
  }
}

extension DurationWords on Words {
  /// "18 s", "2 min 5 s", "1 h 20 min", "3 days".
  String duration(Duration time) {
    final minutes = time.inMinutes;
    if (time.inDays >= 2) return whenDays(time.inDays);
    if (minutes >= 60) {
      return minutes % 60 == 0
          ? whenHours(time.inHours)
          : whenHoursMinutes(time.inHours, minutes % 60);
    }
    if (minutes == 0) return whenSeconds(time.inSeconds);
    return minutes >= 10 || time.inSeconds % 60 == 0
        ? whenMinutes(minutes)
        : whenMinutesSeconds(minutes, time.inSeconds % 60);
  }
}
