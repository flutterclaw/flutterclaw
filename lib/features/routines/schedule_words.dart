import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show CronExpression;
import 'package:intl/intl.dart';

import '../../words/words.dart';
import 'schedule/phrase.dart';
import 'schedule/zones.dart';
import 'trigger_words.dart';

/// Schedules in the words of the user.
extension ScheduleWords on Words {
  /// "Weekdays at 7:30", "Every 3 days", "Once · Tomorrow, 9:00". Times are
  /// those of the clock the schedule is set by.
  String schedule(RoutineTiming timing, When when) => switch (timing) {
    RunOnce(:final at) => routinesOnce(when.full(at)),
    RunEvery(:final interval) => everyInterval(interval),
    RunByHand() => routinesByHand,
    RunOnEvent(trigger: final awaited) => trigger(awaited),
    RunByCron(:final expression) => cronSchedule(expression, when),
    RunOtherwise(:final text) => text,
  };

  /// Like [schedule], with the place whose clock it is when that differs from
  /// this phone at [now].
  String scheduleWithZone(RoutineTiming timing, When when, DateTime now) {
    final said = schedule(timing, when);
    final place = foreignPlace(timing, now);
    return place == null ? said : routinesInZone(said, place);
  }

  String everyInterval(Duration interval) {
    if (interval.inSeconds % 60 != 0) return duration(interval);
    final minutes = interval.inMinutes;
    if (minutes % (7 * 24 * 60) == 0) {
      final weeks = minutes ~/ (7 * 24 * 60);
      return weeks == 1 ? routinesEveryWeek : routinesEveryWeeks(weeks);
    }
    if (minutes % (24 * 60) == 0) {
      final days = minutes ~/ (24 * 60);
      return days == 1 ? routinesEveryDay : routinesEveryDays(days);
    }
    return minutes % 60 == 0
        ? _everyHours(minutes ~/ 60)
        : _everyMinutes(minutes);
  }

  // One has texts of its own, because the plural form for one is also that of
  // 21 in some languages.
  String _everyMinutes(int count) =>
      count == 1 ? routinesEveryMinute : routinesEveryMinutes(count);

  String _everyHours(int count, [int minute = 0]) {
    if (minute == 0) {
      return count == 1 ? routinesEveryHour : routinesEveryHours(count);
    }
    final past = '$minute'.padLeft(2, '0');
    return count == 1
        ? routinesEveryHourAt(past)
        : routinesEveryHoursAt(count, past);
  }

  /// A cron expression in a sentence, or that it is one of its own kind.
  String cronSchedule(String expression, When when) {
    final cron = CronExpression.tryParse(expression);
    final phrase = cron == null ? null : CronPhrase.of(cron);
    if (phrase == null) return routinesCustom;
    var said = switch (phrase.rhythm) {
      AtTimes(:final times) => _atTimes(
        list([for (final (hour, minute) in times) clock(when, hour, minute)]),
        phrase.days,
      ),
      EveryMinutes(:final every, :final window, :final last) => _restricted(
        _between(_everyMinutes(every), window, (0, last), when),
        phrase.days,
      ),
      EveryHours(:final every, :final minute, :final window) => _restricted(
        _between(_everyHours(every, minute), window, (minute, minute), when),
        phrase.days,
      ),
    };
    if (phrase.months case final months?) {
      final names = [for (final month in months) monthName(month)];
      said = routinesAlso(said, routinesInMonths(list(names)));
    }
    return begin(said);
  }

  /// "7:30" for the time of a day, with 12 or 24 hours as the phone is set.
  String clock(When when, int hour, int minute) =>
      // A day on which no clock changes.
      when.time(DateTime(2001, 1, 3, hour, minute));

  String _atTimes(String times, DayRule days) => switch (days) {
    EveryDay() => routinesDaily(times),
    Weekdays(:final days) when _isWorkweek(days) => routinesWorkdays(times),
    Weekdays(:final days) when _isWeekend(days) => routinesWeekends(times),
    Weekdays(:final days) when days.length == 1 => routinesEveryWeekday(
      weekdayName(days.single),
      times,
    ),
    Weekdays(:final days) => routinesOnDays(weekdayList(days), times),
    MonthDays(days: [final day]) => routinesMonthly(
      routinesMonthDay(day),
      times,
    ),
    MonthDays(:final days) => routinesMonthlyDays(monthDays(days), times),
    YearDay(:final month, :final day) => routinesYearly(
      dayOfYear(month, day),
      times,
    ),
  };

  String _restricted(String what, DayRule days) {
    final limit = switch (days) {
      EveryDay() => null,
      Weekdays(:final days) when _isWorkweek(days) => routinesOnWorkdays,
      Weekdays(:final days) when _isWeekend(days) => routinesOnWeekends,
      Weekdays(:final days) => routinesOnNamedDays(weekdayList(days)),
      MonthDays(:final days) => routinesOnMonthDays(
        days.length,
        monthDays(days),
      ),
      YearDay(:final month, :final day) => routinesOnDate(
        dayOfYear(month, day),
      ),
    };
    return limit == null ? what : routinesAlso(what, limit);
  }

  /// "1 and 15", each written as the language writes the days of a month.
  String monthDays(Iterable<int> days) =>
      list([for (final day in days) routinesMonthDay(day)]);

  /// [minutes] are those of the first and of the last run.
  String _between(
    String what,
    (int, int)? hours,
    (int, int) minutes,
    When when,
  ) => hours == null
      ? what
      : routinesBetween(
          what,
          clock(when, hours.$1, minutes.$1),
          clock(when, hours.$2, minutes.$2),
        );

  /// "December 24".
  String dayOfYear(int month, int day) =>
      // A leap year, so that the 29th of February is one.
      DateFormat.MMMMd(localeName).format(DateTime(2000, month, day));

  static bool _isWorkweek(Set<int> days) =>
      days.length == 5 && !days.contains(6) && !days.contains(7);

  static bool _isWeekend(Set<int> days) =>
      days.length == 2 && days.contains(6) && days.contains(7);

  /// [day] is 1 for Monday. In full, or short for lists and buttons. As inside a
  /// sentence, so [begin] it where it stands alone.
  String weekdayName(int day, {bool short = false}) =>
      // The 1st of January 2001 was a Monday.
      DateFormat(
        short ? 'ccc' : 'cccc',
        localeName,
      ).format(DateTime(2001, 1, day));

  /// [day] on a round button, in one letter. Where that makes two days look the
  /// same and the language has names of two letters, in two: "Mo", "Di".
  String weekdayLetter(int day) {
    String letter(int day) =>
        DateFormat('ccccc', localeName).format(DateTime(2001, 1, day));
    final names = [for (final day in week) weekdayName(day, short: true)];
    final isClear = {for (final day in week) letter(day)}.length == week.length;
    return isClear || names.any((name) => name.length > 2)
        ? letter(day)
        : begin(weekdayName(day, short: true));
  }

  /// [month] is 1 for January. In full, or short for buttons. As inside a
  /// sentence, like [weekdayName].
  String monthName(int month, {bool short = false}) => DateFormat(
    short ? 'LLL' : 'LLLL',
    localeName,
  ).format(DateTime(2001, month));

  /// The seven days, beginning with the one the language begins its week with.
  List<int> get week {
    // 0 is Monday.
    final first = DateFormat.yMd(localeName).dateSymbols.FIRSTDAYOFWEEK;
    return [for (var i = 0; i < 7; i++) (first + i) % 7 + 1];
  }

  /// "Mon, Wed and Fri", in the order of the week.
  String weekdayList(Set<int> days) => list([
    for (final day in week)
      if (days.contains(day)) weekdayName(day, short: true),
  ]);

  /// "Berlin" when the clock [timing] is set by is not that of this phone
  /// around [now].
  String? foreignPlace(RoutineTiming timing, DateTime now) {
    if (timing case RunByCron(:final timeZone?)) {
      final zone = RoutineZone.named(timeZone);
      // A year in two halves, so that different summer times are noticed.
      final differs =
          zone == null ||
          [
            now,
            now.add(const Duration(days: 182)),
          ].any((at) => zone.offsetAt(at) != RoutineZone.phone.offsetAt(at));
      if (differs) return placeOf(timeZone);
    }
    return null;
  }

  /// "America/Argentina/Buenos_Aires" is "Buenos Aires".
  String placeOf(String timeZone) =>
      timeZone.split('/').last.replaceAll('_', ' ');
}
