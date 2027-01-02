import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../api/refusal.dart';
import '../../services/cron/schedule_text.dart';

/// The time zone a call means: the one it names, and otherwise that of the
/// routine it changes, [present]. An empty text stands for that of the phone.
String? _zoneIn(JsonMap arguments, CronSchedule? present) {
  final named = arguments.str('timezone')?.trim();
  if (named != null) return named.isEmpty ? null : named;
  return present is RunOnCron ? present.timeZone : null;
}

/// What `schedule` and `timezone` of a call say about the times of a routine,
/// or null when they leave [present] as it is.
CronSchedule? timesIn(
  JsonMap arguments, {
  required DateTime now,
  CronSchedule? present,
  String? phoneZone,
}) {
  final zone = _zoneIn(arguments, present);
  return switch (arguments.text('schedule')) {
    final text? => parseScheduleText(
      text,
      now: now,
      timeZone: zone,
      phoneZone: phoneZone,
    ),
    null when present is RunOnCron && arguments.str('timezone') != null =>
      RunOnCron(present.expression, timeZone: zone),
    null => null,
  };
}

/// The same for the card of the call: in the words of the agent, and with the
/// zone when it does not follow the phone.
String? shownTimes(
  JsonMap arguments, {
  required DateTime now,
  CronSchedule? present,
}) {
  final CronSchedule? times;
  try {
    times = timesIn(arguments, now: now, present: present);
  } on RuntimeRefusal {
    return arguments.text('schedule');
  }
  return switch (times) {
    RunOnCron(:final expression, :final timeZone?) =>
      '${arguments.text('schedule') ?? expression} ($timeZone)',
    RunOnCron(:final expression) => arguments.text('schedule') ?? expression,
    _ => arguments.text('schedule'),
  };
}

/// Tells an agent that gave a new time without a zone by which clock it was
/// read: the user may have meant their own.
String? keptZone(
  JsonMap arguments, {
  required CronSchedule before,
  required CronSchedule after,
  String? phoneZone,
}) => switch ((before, after)) {
  (RunOnCron(:final timeZone?), RunOnCron() || RunOnce())
      when arguments.text('schedule') != null &&
          arguments.str('timezone') == null &&
          timeZone != phoneZone =>
    'The routine is still in the time zone $timeZone, so the new time was read '
        'by the clock there. If the user meant their own clock, call update '
        "again with this schedule and timezone ''.",
  _ => null,
};
