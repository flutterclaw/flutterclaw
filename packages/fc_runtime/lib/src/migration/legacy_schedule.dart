import 'package:fc_core/fc_core.dart';

import '../api/cron.dart';
import '../api/refusal.dart';
import '../services/cron/cron_expression.dart';
import '../services/cron/schedule_times.dart';
import '../services/shared/text.dart';
import 'legacy_files.dart';
import 'migration_report.dart';

/// When a scheduled task of version 1 ran, in the words of version 2.
final class LegacySchedule {
  const LegacySchedule._(this.schedule, this.issue, this.anchor);

  /// Reads it from an entry of `jobs.json`.
  factory LegacySchedule.of(JsonMap json, {required DateTime now}) {
    final (schedule, issue) = _read(json, now);
    final next = legacyTime(json['next_run_at']);
    final created = legacyTime(json['created_at']);
    return LegacySchedule._(schedule, issue, switch (schedule) {
      RunEvery(:final interval) when next != null => _beatBefore(
        next,
        interval,
        created == null || created.isAfter(now) ? now : created,
      ),
      _ => created,
    });
  }

  /// For a paused routine whose own schedule cannot be stored.
  static const CronSchedule _any = RunOnCron('0 9 * * *');

  final CronSchedule schedule;

  /// Why it cannot run like that.
  final RoutineIssue? issue;

  /// When it was made. An interval counts from here, and version 1 counted from
  /// the end of each run: so it is the beat before, with which the next run comes
  /// when version 1 had planned it.
  final DateTime? anchor;

  static DateTime _beatBefore(DateTime next, Duration interval, DateTime at) {
    final step = interval.inMicroseconds;
    final between = next.difference(at).inMicroseconds;
    final beats = between <= 0 ? 0 : (between + step - 1) ~/ step;
    return next.subtract(interval * beats);
  }

  /// Version 1 took a day of the month without limits for a match of the weekday,
  /// and the other way around, so it ran every day.
  bool get wasDaily {
    final schedule = this.schedule;
    if (schedule is! RunOnCron) return false;
    final fields = schedule.expression.split(' ');
    return fields.length == 5 && (fields[2] == '*') != (fields[4] == '*');
  }

  static (CronSchedule, RoutineIssue?) _read(JsonMap json, DateTime now) {
    final seconds = json.integer('interval_seconds');
    final expression = json.text('cron_expression');
    if (!(json.boolean('repeat') ?? true)) {
      final at = legacyTime(json['next_run_at']);
      if (at != null) {
        // Version 1 removed it once it was done, so what is still there was not.
        final mayBeDone = json.str('last_status') == 'running';
        return (RunOnce(at), mayBeDone ? RoutineIssue.missed : null);
      }
      return (_from(expression, seconds, now) ?? _any, RoutineIssue.schedule);
    }
    final schedule = _from(expression, seconds, now);
    if (schedule == null) return (_any, RoutineIssue.schedule);
    if (schedule is! RunOnCron || !_needsBothDays(schedule.expression)) {
      return (schedule, null);
    }
    return switch (_withBothDays(schedule.expression)) {
      final expression? => (RunOnCron(expression), null),
      null => (schedule, RoutineIssue.dayAndWeekday),
    };
  }

  /// The same days in the way cron says that both have to match, which is a
  /// field that begins with `*`: `1-7 * 1`, the first Monday of the month, is
  /// `*/31,1-7 * 1`. Null when it cannot say it: such a field always has the
  /// first of the month, or Sunday.
  static String? _withBothDays(String expression) {
    final cron = CronExpression.parse(expression);
    final fields = [...cron.fields];
    if (cron.days.first == 1) {
      fields[CronField.day.index] = '*/31,${fields[CronField.day.index]}';
    } else if (cron.weekdays.contains(0)) {
      final field = CronField.weekday.index;
      fields[field] = '*/7,${fields[field]}';
    } else {
      return null;
    }
    return fields.join(' ');
  }

  /// Null when version 2 could not run it.
  static CronSchedule? _from(String? expression, int? seconds, DateTime now) {
    final CronSchedule schedule;
    if (expression != null) {
      schedule = RunOnCron(_inItsFields(oneLine(expression)));
    } else if (seconds != null && seconds > 0 && seconds < 1 << 40) {
      schedule = RunEvery(Duration(minutes: (seconds / 60).ceil()));
    } else {
      return null;
    }
    try {
      const ScheduleTimes(phoneZone: null).check(schedule, now: now);
      return schedule;
    } on RuntimeRefusal {
      return null;
    }
  }

  /// The same times in fields that cron takes. Version 1 let a step be larger than
  /// its field, which leaves the first value: `*/60` was each full hour, and in the
  /// field of the hours `*/24` was midnight. It also took weekdays that end before
  /// they begin.
  static String _inItsFields(String expression) {
    final fields = expression.split(' ');
    if (fields.length != 5) return expression;
    const ends = [(0, 59), (0, 23), (1, 31), (1, 12), (0, 7)];
    return [
      for (final (index, field) in fields.indexed)
        [
          for (final part in field.split(','))
            _inItsField(
              part,
              ends[index],
              isWeekday: index == CronField.weekday.index,
            ),
        ].join(','),
    ].join(' ');
  }

  static String _inItsField(
    String part,
    (int, int) ends, {
    required bool isWeekday,
  }) {
    final (first, last) = ends;
    if (RegExp(r'^(\*|\d+)(?:-\d+)?/(\d+)$').firstMatch(part) case final it?
        when (int.tryParse(it[2]!) ?? last + 1) > last) {
      return it[1] == '*' ? '$first' : it[1]!;
    }
    if (!isWeekday) return part;
    final range = RegExp(r'^([1-7])-([1-6])$').firstMatch(part);
    if (range == null) return part;
    final (from, to) = (int.parse(range[1]!), int.parse(range[2]!));
    return from <= to
        ? part
        : [for (var day = from; day <= to + 7; day++) day % 7].join(',');
  }

  static bool _needsBothDays(String expression) {
    final fields = expression.split(' ');
    bool isRestricted(String field) =>
        !field.startsWith('*') && !field.startsWith('?');
    return fields.length == 5 &&
        isRestricted(fields[2]) &&
        isRestricted(fields[4]);
  }
}
