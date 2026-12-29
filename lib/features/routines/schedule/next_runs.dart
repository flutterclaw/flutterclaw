import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show CronExpression;

import 'zones.dart';

/// Why a run is not quite at the time that was written.
enum ClockNote {
  /// The clocks skip the written time that day, so it runs when they have moved.
  skippedHour,

  /// The written time comes twice that day; it runs the first time.
  repeatedHour,
}

final class NextRun {
  const NextRun(this.at, [this.note, this.written]);

  /// In UTC.
  final DateTime at;
  final ClockNote? note;

  /// With a [note], what the clock of the schedule should have shown.
  final DateTime? written;

  @override
  bool operator ==(Object other) =>
      other is NextRun && other.at.isAtSameMomentAs(at) && other.note == note;

  @override
  int get hashCode => Object.hash(at.millisecondsSinceEpoch, note);

  @override
  String toString() => 'NextRun($at, $note)';
}

/// The first [count] times after [from] at which [timing] is due, reading a
/// cron expression with the clock of [zone].
///
/// An interval counts from [anchor], a time it is known to run at. Empty for
/// what cannot be computed: a schedule this app does not know, an expression it
/// cannot read, or a day that never comes.
List<NextRun> nextRuns(
  RoutineTiming timing,
  DateTime from,
  RoutineZone zone, {
  DateTime? anchor,
  int count = 3,
}) {
  final after = from.toUtc();
  switch (timing) {
    case RunOnce(:final at):
      return [if (at.isAfter(after)) NextRun(at.toUtc())];
    case RunEvery(:final interval):
      if (interval <= Duration.zero) return const [];
      var next = (anchor ?? from.add(interval)).toUtc();
      if (!next.isAfter(after)) {
        final beats = after.difference(next).inMicroseconds;
        next = next.add(interval * (beats ~/ interval.inMicroseconds + 1));
      }
      return [for (var i = 0; i < count; i++) NextRun(next.add(interval * i))];
    case RunByCron(:final expression):
      final cron = CronExpression.tryParse(expression);
      return cron == null ? const [] : _byCron(cron, after, zone, count);
    case RunByHand() || RunOnEvent() || RunOtherwise():
      return const [];
  }
}

List<NextRun> _byCron(
  CronExpression cron,
  DateTime after,
  RoutineZone zone,
  int count,
) {
  final local = zone.wallClock(after);
  // One day early, because the end of a gap may belong to the day before. Days
  // are counted in UTC, where all of them have 24 hours.
  var day = DateTime.utc(local.year, local.month, local.day - 1);
  // Only the 29th of February takes long: at most 8 years, around 2100.
  final last = DateTime.utc(local.year + 9);
  final found = <NextRun>[];
  while (day.isBefore(last) && found.length < count) {
    if (cron.runsOn(day)) {
      found.addAll(_onDay(cron, day, after, zone, count - found.length));
    }
    day = DateTime.utc(day.year, day.month, day.day + 1);
  }
  return found;
}

List<NextRun> _onDay(
  CronExpression cron,
  DateTime day,
  DateTime after,
  RoutineZone zone,
  int wanted,
) {
  // An ordinary day has one offset, and its times are in order.
  final isPlain =
      zone.offsetAt(day.subtract(const Duration(days: 1))) ==
      zone.offsetAt(day.add(const Duration(days: 2)));
  final runs = <NextRun>[];
  final seen = <int>{};
  void add(DateTime at, [ClockNote? note, DateTime? written]) {
    if (at.isAfter(after) && seen.add(at.millisecondsSinceEpoch)) {
      runs.add(NextRun(at, note, written));
    }
  }

  for (final hour in cron.hours) {
    for (final minute in cron.minutes) {
      final wall = day.add(Duration(hours: hour, minutes: minute));
      if (isPlain) {
        add(wall.subtract(zone.offsetAt(wall)));
        if (runs.length == wanted) return runs;
        continue;
      }
      switch (zone.instantsOf(wall)) {
        case [final first, final second] when cron.followsClock:
          add(first);
          add(second);
        case [final first, _]:
          add(first, ClockNote.repeatedHour, wall);
        case [final only]:
          add(only);
        case _:
          if (!cron.followsClock) {
            add(zone.gapEnd(wall), ClockNote.skippedHour, wall);
          }
      }
    }
  }
  runs.sort((a, b) => a.at.compareTo(b.at));
  return runs.length > wanted ? runs.sublist(0, wanted) : runs;
}
