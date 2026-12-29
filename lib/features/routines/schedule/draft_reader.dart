import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcTime;
import 'package:fc_runtime/fc_runtime.dart' show CronExpression, CronField;
import 'package:flutter/foundation.dart' show listEquals, setEquals;

import 'draft.dart';
import 'trigger_draft.dart';

/// [timing] in the fields of a form, starting from [empty]. Null for what this
/// app cannot edit.
ScheduleDraft? readDraft(RoutineTiming timing, ScheduleDraft empty) {
  switch (timing) {
    case RunByHand():
      return empty.copyWith(kind: RepeatKind.byHand);
    case RunOnce(:final at):
      final local = at.toLocal();
      return empty.copyWith(
        kind: RepeatKind.once,
        date: DateTime(local.year, local.month, local.day),
        times: [FcTime.of(local)],
      );
    case RunEvery(:final interval):
      final unit = IntervalUnit.values.lastWhere(
        (unit) => interval.inSeconds % unit.length.inSeconds == 0,
        orElse: () => IntervalUnit.minutes,
      );
      return empty.copyWith(
        kind: RepeatKind.interval,
        unit: unit,
        count: interval.inSeconds ~/ unit.length.inSeconds,
      );
    case RunByCron(:final expression, :final timeZone):
      return _ofCron(
        expression,
        empty.copyWith(timeZone: timeZone, expression: expression),
      );
    case RunOnEvent(:final trigger):
      return empty.copyWith(
        kind: RepeatKind.event,
        trigger: TriggerDraft.of(trigger),
      );
    case RunOtherwise():
      return null;
  }
}

ScheduleDraft _ofCron(String expression, ScheduleDraft empty) {
  final written = empty.copyWith(kind: RepeatKind.cron);
  final cron = CronExpression.tryParse(expression);
  if (cron == null) return written;
  // "9-17" was meant as a stretch of time, and "9,10,11" as three times.
  final isStretch = cron.fields[CronField.hour.index].contains(RegExp('[*/-]'));
  final forms = isStretch
      ? [..._intervals(cron, empty), ?_atTimes(cron, empty)]
      : [?_atTimes(cron, empty), ..._intervals(cron, empty)];
  // A form that would save something else is none: whatever it cannot say would
  // be lost without a word.
  return forms.where((form) => _says(form, cron)).firstOrNull ?? written;
}

bool _says(ScheduleDraft form, CronExpression cron) {
  final own = switch (form.timing) {
    RunByCron(:final expression) => CronExpression.tryParse(expression),
    _ => null,
  };
  return own != null &&
      listEquals(own.minutes, cron.minutes) &&
      listEquals(own.hours, cron.hours) &&
      listEquals(own.days, cron.days) &&
      listEquals(own.months, cron.months) &&
      setEquals(own.weekdays, cron.weekdays) &&
      own.followsClock == cron.followsClock &&
      _eitherDay(own) == _eitherDay(cron);
}

/// Whether one of the two days is enough.
bool _eitherDay(CronExpression cron) =>
    !cron.fields[CronField.day.index].startsWith(RegExp('[*?]')) &&
    !cron.fields[CronField.weekday.index].startsWith(RegExp('[*?]'));

Set<int> _weekdays(CronExpression cron) => {
  for (final day in cron.weekdays) day == 0 ? 7 : day,
};

/// Fixed times of the day, on whatever days.
ScheduleDraft? _atTimes(CronExpression cron, ScheduleDraft empty) {
  if (cron.minutes.length * cron.hours.length > 6) return null;
  final form = empty.copyWith(
    times: [
      for (final hour in cron.hours)
        for (final minute in cron.minutes) FcTime(hour, minute),
    ],
  );
  if (cron.weekdays.length < 7) {
    return form.copyWith(kind: RepeatKind.days, weekdays: _weekdays(cron));
  }
  if (cron.days.length == 31) return form.copyWith(kind: RepeatKind.daily);
  if (cron.days.length == 1 && cron.months.length == 1) {
    return form.copyWith(
      kind: RepeatKind.yearly,
      date: _comingDay(cron.months.single, cron.days.single, empty.date),
    );
  }
  return form.copyWith(
    kind: RepeatKind.monthly,
    monthDays: {...cron.days},
    months: {...cron.months},
  );
}

/// The next [day] of [month] from [from] on. A day that no year has becomes
/// another one, which [_says] notices.
DateTime _comingDay(int month, int day, DateTime from) {
  for (var year = from.year; ; year++) {
    final date = DateTime(year, month, day);
    final exists = date.month == month;
    if (!exists && year < from.year + 9) continue;
    if (!exists || !date.isBefore(from)) return date;
  }
}

/// Every so many minutes or hours.
Iterable<ScheduleDraft> _intervals(
  CronExpression cron,
  ScheduleDraft empty,
) sync* {
  final form = empty.copyWith(
    kind: RepeatKind.interval,
    intervalDays: _weekdays(cron),
  );
  final hours = cron.hours;
  if (cron.minutes.length > 1) {
    final minutes = form.copyWith(
      unit: IntervalUnit.minutes,
      count: cron.minutes[1] - cron.minutes[0],
    );
    yield minutes.copyWith(isOnTheClock: true);
    yield minutes.copyWith(
      window: () => HourWindow(hours.first, hours.last + 1),
    );
  } else if (hours.length > 1) {
    final every = form.copyWith(
      unit: IntervalUnit.hours,
      count: hours[1] - hours[0],
      minute: cron.minutes.single,
    );
    yield every.copyWith(isOnTheClock: true);
    yield every.copyWith(window: () => HourWindow(hours.first, hours.last));
  }
}
