import 'package:timezone/timezone.dart' as tz;

import '../../api/cron.dart';
import '../../kernel/refuse.dart';
import '../../kernel/zones.dart';
import 'cron_expression.dart';
import 'trigger_rules.dart';

/// Computes when a schedule is due.
final class ScheduleTimes {
  const ScheduleTimes({required this.phoneZone});

  /// Time zone of the phone, for schedules that follow it. Null is UTC.
  final String? phoneZone;

  /// The first time after [after], or null when there is none.
  ///
  /// Intervals count from [anchor], the creation of the job, so they keep their
  /// beat however late a run starts.
  DateTime? next(
    CronSchedule schedule, {
    required DateTime after,
    required DateTime anchor,
  }) {
    switch (schedule) {
      case RunOnce(:final at):
        return at.isAfter(after) ? at.toUtc() : null;
      case RunEvery(:final interval):
        return _beat(interval, after: after, anchor: anchor);
      case RunOnCron(:final expression, :final timeZone):
        return CronExpression.parse(expression)
            .nextAfter(after.toUtc(), _zone(timeZone));
      // The next look. What happened has a time of its own.
      case RunWhen(trigger: LooksAgain(:final every)):
        return _beat(every, after: after, anchor: anchor);
      case RunWhen() || RunByHand():
        return null;
    }
  }

  static DateTime _beat(
    Duration interval, {
    required DateTime after,
    required DateTime anchor,
  }) {
    final step = interval.inMicroseconds;
    final passed = after.difference(anchor).inMicroseconds;
    // Rounded down, also for a clock that was set back before the anchor.
    final beats = (passed - passed % step) ~/ step + 1;
    return anchor.toUtc().add(Duration(microseconds: beats * step));
  }

  /// Up to [count] times after [now], none for [RunWhen]. Refuses what [check] refuses.
  List<DateTime> upcoming(
    CronSchedule schedule, {
    required DateTime now,
    required int count,
  }) {
    check(schedule, now: now);
    // Nobody knows when something will happen.
    if (schedule is RunWhen) return const [];
    final times = <DateTime>[];
    while (times.length < count) {
      final at = next(schedule, after: times.lastOrNull ?? now, anchor: now);
      if (at == null) break;
      times.add(at);
    }
    return times;
  }

  tz.Location _zone(String? name) => zoneOrUtc(name ?? phoneZone);

  /// Refuses a schedule that is malformed or will never be due after [now].
  void check(CronSchedule schedule, {required DateTime now}) {
    switch (schedule) {
      case RunOnce(:final at):
        if (!at.isAfter(now)) {
          throw invalid('schedule', 'This time is in the past.');
        }
      case RunEvery(:final interval):
        if (interval < const Duration(minutes: 1)) {
          throw invalid('schedule', 'The shortest interval is one minute.');
        }
        if (interval > const Duration(days: 366)) {
          throw invalid('schedule', 'The longest interval is one year.');
        }
      case RunOnCron(:final expression, :final timeZone):
        if (timeZone != null && findZone(timeZone) == null) {
          throw invalid('schedule', 'There is no time zone "$timeZone".');
        }
        final CronExpression parsed;
        try {
          parsed = CronExpression.parse(expression);
        } on FormatException catch (error) {
          throw invalid('schedule', error.message);
        }
        if (parsed.nextAfter(now, _zone(timeZone)) == null) {
          throw invalid('schedule', 'There is no such day in any year.');
        }
      case RunWhen(:final trigger):
        checkTrigger(trigger);
      case RunByHand():
    }
  }
}
