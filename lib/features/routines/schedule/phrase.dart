import 'package:fc_runtime/fc_runtime.dart' show CronExpression, CronField;

/// What a cron expression says, in pieces that can be put into any language.
final class CronPhrase {
  const CronPhrase(this.rhythm, {this.days = const EveryDay(), this.months});

  /// Null when it is nothing that can be said in a few words.
  static CronPhrase? of(CronExpression cron) {
    final rhythm = _rhythm(cron);
    if (rhythm == null) return null;
    bool isAny(String field) => field == '*' || field == '?';
    final anyDate = isAny(cron.fields[CronField.day.index]);
    final anyWeekday =
        isAny(cron.fields[CronField.weekday.index]) ||
        cron.weekdays.length == 7;
    final months = cron.months.length == 12 ? null : cron.months;
    // With both days restricted one of them is enough, which no short sentence
    // says well.
    if (!anyDate && !anyWeekday) return null;
    if (!anyDate) {
      if (cron.days.length > 5) return null;
      if (months case [final month] when cron.days.length == 1) {
        return CronPhrase(rhythm, days: YearDay(month, cron.days.single));
      }
      return CronPhrase(rhythm, days: MonthDays(cron.days), months: months);
    }
    return CronPhrase(
      rhythm,
      days: anyWeekday
          ? const EveryDay()
          : Weekdays({for (final day in cron.weekdays) day == 0 ? 7 : day}),
      months: months,
    );
  }

  static Rhythm? _rhythm(CronExpression cron) {
    final minutes = cron.minutes;
    final hours = cron.hours;
    if (minutes.length * hours.length <= 4) {
      return AtTimes([
        for (final hour in hours)
          for (final minute in minutes) (hour, minute),
      ]);
    }
    if (minutes.length == 1) {
      final minute = minutes.single;
      if (hours.length == 24) return EveryHours(1, minute: minute);
      if (_step(hours, 24) case final every?) {
        return EveryHours(every, minute: minute);
      }
      final every = hours[1] - hours[0];
      return _isRun(hours, every)
          ? EveryHours(every, minute: minute, window: (hours.first, hours.last))
          : null;
    }
    final every = minutes.length == 60 ? 1 : _step(minutes, 60);
    if (every == null) return null;
    if (hours.length == 24) return EveryMinutes(every);
    return _isRun(hours, 1)
        ? EveryMinutes(
            every,
            last: minutes.last,
            window: (hours.first, hours.last),
          )
        : null;
  }

  /// The step of values that start at 0 and divide [round] evenly.
  static int? _step(List<int> values, int round) {
    if (values.length < 2 || values.first != 0) return null;
    final step = values[1];
    if (step * values.length != round) return null;
    for (var i = 0; i < values.length; i++) {
      if (values[i] != i * step) return null;
    }
    return step;
  }

  static bool _isRun(List<int> values, int step) {
    for (var i = 1; i < values.length; i++) {
      if (values[i] - values[i - 1] != step) return false;
    }
    return true;
  }

  final Rhythm rhythm;
  final DayRule days;

  /// 1 to 12. Null for all of them.
  final List<int>? months;
}

/// How often in a day.
sealed class Rhythm {
  const Rhythm();
}

final class AtTimes extends Rhythm {
  const AtTimes(this.times);

  /// Hour and minute.
  final List<(int, int)> times;
}

final class EveryMinutes extends Rhythm {
  const EveryMinutes(this.every, {this.window, this.last = 59});

  final int every;

  /// The last minute of an hour in which it runs.
  final int last;

  /// The first and the last hour. Null for the whole day.
  final (int, int)? window;
}

final class EveryHours extends Rhythm {
  const EveryHours(this.every, {required this.minute, this.window});

  final int every;

  /// Past the hour.
  final int minute;

  /// The first and the last hour. Null for the whole day.
  final (int, int)? window;
}

/// Which days.
sealed class DayRule {
  const DayRule();
}

final class EveryDay extends DayRule {
  const EveryDay();
}

final class Weekdays extends DayRule {
  const Weekdays(this.days);

  /// 1 is Monday.
  final Set<int> days;
}

final class MonthDays extends DayRule {
  const MonthDays(this.days);

  final List<int> days;
}

final class YearDay extends DayRule {
  const YearDay(this.month, this.day);

  final int month;
  final int day;
}
