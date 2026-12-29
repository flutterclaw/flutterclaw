import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcTime;
import 'package:fc_runtime/fc_runtime.dart' show CronExpression;
import 'package:flutter/foundation.dart';

import 'draft_reader.dart';
import 'next_runs.dart';
import 'trigger_draft.dart';
import 'zones.dart';

/// The ways to say when, as the editor offers them.
enum RepeatKind {
  once,
  daily,
  days,
  monthly,
  yearly,
  interval,

  /// Something has to happen, see [ScheduleDraft.trigger].
  event,
  byHand,
  cron,
}

enum IntervalUnit {
  minutes(Duration(minutes: 1)),
  hours(Duration(hours: 1)),
  days(Duration(days: 1)),
  weeks(Duration(days: 7));

  const IntervalUnit(this.length);

  final Duration length;

  /// Whether it can be kept to some hours and days.
  bool get isShort => this == minutes || this == hours;
}

/// What keeps a schedule from being saved.
enum ScheduleProblem {
  /// The one time is over.
  past,

  /// No day of the week or of the month is chosen.
  noDays,
  noMonths,

  /// The interval is not a number from 1 on, or longer than a year.
  interval,

  /// The times differ in their minutes, which one expression cannot say.
  times,

  /// The interval does not fit into an hour or a day, so that it would not be
  /// even between two hours of the day.
  uneven,

  /// The last hour does not come after the first one.
  hours,

  /// The expression cannot be read; see [CronExpression.parse].
  cron,

  /// It names a day that no year has.
  never,

  /// The page, the file or the place is missing or cannot be read.
  trigger,
}

/// The hours of a day in which something repeats: 9 and 18.
@immutable
final class HourWindow {
  const HourWindow(this.from, this.until);

  /// 0 to 23.
  final int from;

  /// 1 to 24.
  final int until;

  @override
  bool operator ==(Object other) =>
      other is HourWindow && other.from == from && other.until == until;

  @override
  int get hashCode => Object.hash(from, until);
}

/// When something is to run, as the form holds it. What was entered for one kind
/// stays when the user looks at another one.
@immutable
final class ScheduleDraft {
  const ScheduleDraft({
    required this.kind,
    required this.date,
    this.times = const [FcTime(9, 0)],
    this.weekdays = workdays,
    this.monthDays = const {1},
    this.months = everyMonth,
    this.count = 30,
    this.unit = IntervalUnit.minutes,
    this.window,
    this.intervalDays = everyDay,
    this.minute = 0,
    this.isOnTheClock = false,
    this.expression = '',
    this.timeZone,
    this.trigger = const TriggerDraft(),
  });

  /// A new one: every day at 9:00.
  factory ScheduleDraft.initial(DateTime now) => ScheduleDraft(
    kind: RepeatKind.daily,
    date: DateTime(now.year, now.month, now.day + 1),
  );

  /// The form of [timing], which is a simple one whenever there is one. Null for
  /// what this app cannot edit.
  static ScheduleDraft? of(RoutineTiming timing, DateTime now) =>
      readDraft(timing, ScheduleDraft.initial(now));

  static const Set<int> workdays = {1, 2, 3, 4, 5};
  static const Set<int> everyDay = {1, 2, 3, 4, 5, 6, 7};
  static const Set<int> everyMonth = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12};

  final RepeatKind kind;

  /// The day of the one time, at midnight of this phone. For
  /// [RepeatKind.yearly], only its day and month count.
  final DateTime date;

  /// Sorted, at least one. The first is that of [RepeatKind.once].
  final List<FcTime> times;

  /// 1 is Monday, as in [DateTime.weekday].
  final Set<int> weekdays;
  final Set<int> monthDays;
  final Set<int> months;

  /// How many [unit]s lie between two runs.
  final int count;
  final IntervalUnit unit;

  /// The hours to which an interval is kept. Null for the whole day.
  final HourWindow? window;

  /// The days of the week to which an interval is kept.
  final Set<int> intervalDays;

  /// Past the hour, for an interval of hours that is [isLimited].
  final int minute;

  /// The interval was read from a schedule that begins with every hour or day,
  /// instead of with the moment it was made. It stays so as long as it can.
  final bool isOnTheClock;
  final String expression;

  /// The IANA name the routine was made with. Null for that of its machine.
  final String? timeZone;

  /// What the routine waits for, with [RepeatKind.event].
  final TriggerDraft trigger;

  FcTime get time => times.first;

  /// The one time. It is that of this phone, because it names an instant.
  DateTime get at =>
      DateTime(date.year, date.month, date.day, time.hour, time.minute);

  /// Whether the interval belongs to certain hours or days.
  bool get isLimited =>
      unit.isShort &&
      (window != null ||
          intervalDays.length < 7 ||
          (isOnTheClock && _fitsTheClock));

  /// Whether the interval is over at the end of an hour or of a day. Otherwise
  /// the clock would cut the last one short.
  bool get _fitsTheClock => switch (unit) {
    IntervalUnit.minutes => count > 0 && 60 % count == 0,
    _ => count > 0 && count < 24,
  };

  /// Whether the machine reads it with a clock, so that the time zone matters.
  bool get usesClock => switch (kind) {
    RepeatKind.once || RepeatKind.byHand || RepeatKind.event => false,
    RepeatKind.interval => isLimited,
    _ => true,
  };

  /// What the routine is told.
  RoutineTiming get timing {
    RoutineTiming cron(String expression) =>
        RunByCron(expression, timeZone: timeZone);
    final minutes = _values({for (final time in times) time.minute});
    final hours = _values({for (final time in times) time.hour});
    return switch (kind) {
      RepeatKind.once => RunOnce(at),
      RepeatKind.daily => cron('$minutes $hours * * *'),
      RepeatKind.days => cron('$minutes $hours * * ${weekdayField(weekdays)}'),
      RepeatKind.monthly => cron(
        '$minutes $hours ${_values(monthDays)} '
        '${months.length == 12 ? '*' : _values(months)} *',
      ),
      RepeatKind.yearly => cron('$minutes $hours ${date.day} ${date.month} *'),
      RepeatKind.interval when !isLimited => RunEvery(unit.length * count),
      RepeatKind.interval => cron(_interval),
      RepeatKind.event => RunOnEvent(trigger.trigger),
      RepeatKind.byHand => const RunByHand(),
      RepeatKind.cron => cron(
        expression.trim().replaceAll(RegExp(r'\s+'), ' '),
      ),
    };
  }

  String get _interval {
    final days = weekdayField(intervalDays);
    final every = count == 1 ? '*' : '*/$count';
    final window = this.window;
    if (unit == IntervalUnit.minutes) {
      final hours = window == null
          ? '*'
          // The last hour is the one that ends then.
          : _range(window.from, window.until - 1);
      return '$every $hours * * $days';
    }
    if (window == null) return '$minute $every * * $days';
    // Until midnight is until the last hour of the day.
    final hours = _range(window.from, window.until.clamp(0, 23));
    return '$minute $hours${count == 1 ? '' : '/$count'} * * $days';
  }

  ScheduleProblem? problem(DateTime now) {
    switch (kind) {
      case RepeatKind.once:
        return at.isAfter(now) ? null : ScheduleProblem.past;
      case RepeatKind.days when weekdays.isEmpty:
      case RepeatKind.monthly when monthDays.isEmpty:
        return ScheduleProblem.noDays;
      case RepeatKind.monthly when months.isEmpty:
        return ScheduleProblem.noMonths;
      case RepeatKind.interval:
        return _intervalProblem;
      case RepeatKind.event:
        return trigger.isComplete ? null : ScheduleProblem.trigger;
      case RepeatKind.byHand:
        return null;
      case RepeatKind.cron when CronExpression.tryParse(expression) == null:
        return ScheduleProblem.cron;
      case RepeatKind.daily || RepeatKind.days when !_canBeOne(times):
      case RepeatKind.monthly || RepeatKind.yearly when !_canBeOne(times):
        return ScheduleProblem.times;
      case RepeatKind.daily || RepeatKind.days:
        return null;
      case RepeatKind.monthly || RepeatKind.yearly || RepeatKind.cron:
        final runs = nextRuns(timing, now, RoutineZone.phone, count: 1);
        return runs.isEmpty ? ScheduleProblem.never : null;
    }
  }

  ScheduleProblem? get _intervalProblem {
    if (count < 1 || unit.length * count > const Duration(days: 366)) {
      return ScheduleProblem.interval;
    }
    if (!unit.isShort) return null;
    if (intervalDays.isEmpty) return ScheduleProblem.noDays;
    if (!isLimited) return null;
    if (window case final window? when window.from >= window.until) {
      return ScheduleProblem.hours;
    }
    return _fitsTheClock && !(unit == IntervalUnit.minutes && count == 60)
        ? null
        : ScheduleProblem.uneven;
  }

  /// Whether one expression can say all [times]: every hour has every minute.
  static bool _canBeOne(List<FcTime> times) =>
      {for (final time in times) time.hour}.length *
          {for (final time in times) time.minute}.length ==
      {...times}.length;

  @override
  bool operator ==(Object other) =>
      other is ScheduleDraft &&
      other.kind == kind &&
      other.date == date &&
      listEquals(other.times, times) &&
      setEquals(other.weekdays, weekdays) &&
      setEquals(other.monthDays, monthDays) &&
      setEquals(other.months, months) &&
      other.count == count &&
      other.unit == unit &&
      other.window == window &&
      setEquals(other.intervalDays, intervalDays) &&
      other.minute == minute &&
      other.isOnTheClock == isOnTheClock &&
      other.expression == expression &&
      other.timeZone == timeZone &&
      other.trigger == trigger;

  @override
  int get hashCode => Object.hash(
    kind,
    date,
    Object.hashAll(times),
    Object.hashAllUnordered(weekdays),
    Object.hashAllUnordered(monthDays),
    Object.hashAllUnordered(months),
    count,
    unit,
    window,
    Object.hashAllUnordered(intervalDays),
    minute,
    isOnTheClock,
    expression,
    timeZone,
    trigger,
  );

  ScheduleDraft copyWith({
    RepeatKind? kind,
    DateTime? date,
    List<FcTime>? times,
    Set<int>? weekdays,
    Set<int>? monthDays,
    Set<int>? months,
    int? count,
    IntervalUnit? unit,
    HourWindow? Function()? window,
    Set<int>? intervalDays,
    int? minute,
    bool? isOnTheClock,
    String? expression,
    String? timeZone,
    TriggerDraft? trigger,
  }) => ScheduleDraft(
    kind: kind ?? this.kind,
    date: date ?? this.date,
    times: times == null
        ? this.times
        : List.unmodifiable({...times}.toList()..sort()),
    weekdays: weekdays ?? this.weekdays,
    monthDays: monthDays ?? this.monthDays,
    months: months ?? this.months,
    count: count ?? this.count,
    unit: unit ?? this.unit,
    window: window == null ? this.window : window(),
    intervalDays: intervalDays ?? this.intervalDays,
    minute: minute ?? this.minute,
    isOnTheClock: isOnTheClock ?? this.isOnTheClock,
    expression: expression ?? this.expression,
    timeZone: timeZone ?? this.timeZone,
    trigger: trigger ?? this.trigger,
  );
}

/// The day-of-week field of cron for [weekdays], 1 being Monday: `1-5`, `0,6`.
String weekdayField(Set<int> weekdays) =>
    weekdays.length == 7 ? '*' : _values({for (final day in weekdays) day % 7});

/// A field of cron: `7`, `1-5`, `1,15`.
String _values(Set<int> values) {
  final sorted = values.toList()..sort();
  final isRun =
      sorted.length > 2 && sorted.last - sorted.first == sorted.length - 1;
  return isRun ? _range(sorted.first, sorted.last) : sorted.join(',');
}

String _range(int from, int to) => from == to ? '$from' : '$from-$to';
