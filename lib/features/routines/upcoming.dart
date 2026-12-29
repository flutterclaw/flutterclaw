import 'package:fc_client/fc_client.dart';

import 'schedule/next_runs.dart';
import 'schedule/zones.dart';

/// The next runs of [routine] with an interval that is not saved yet. Each
/// program counts it from something else.
List<NextRun> runsOfNewInterval(
  Routine routine,
  RunEvery timing,
  MachineKind kind,
  DateTime now,
) {
  final afterLast = kind == MachineKind.openClaw
      ? routine.lastRunAt?.add(timing.interval)
      : null;
  return nextRuns(
    timing,
    now,
    RoutineZone.phone,
    anchor: afterLast != null && afterLast.isAfter(now)
        ? afterLast
        : routine.countsFrom,
  );
}

/// The next runs of a routine, as far as this phone can know them.
final class Upcoming {
  const Upcoming(this.runs, {this.isByMachineClock = false});

  /// [clock] is that of the machine, or null when nothing tells what it shows.
  factory Upcoming.of(Routine routine, DateTime now, RoutineZone? clock) {
    final next = routine.nextRunAt;
    final known = [
      if (next != null && next.isAfter(now)) NextRun(next.toUtc()),
    ];
    switch (routine.timing) {
      case RunOnce():
        return Upcoming(nextRuns(routine.timing, now, RoutineZone.phone));
      case RunEvery():
        // Without the time of one run, the beat is unknown.
        if (next == null) return Upcoming(known);
        return Upcoming(
          nextRuns(routine.timing, now, RoutineZone.phone, anchor: next),
        );
      case RunByCron(:final timeZone):
        final zone = timeZone == null ? clock : RoutineZone.named(timeZone);
        final runs = nextRuns(routine.timing, now, zone ?? RoutineZone.phone);
        if (zone != null) return Upcoming(runs);
        // When what the machine says is what this phone computes, both clocks
        // agree.
        final agrees =
            next != null &&
            runs.isNotEmpty &&
            runs.first.at.difference(next).abs() < const Duration(minutes: 1);
        return agrees
            ? Upcoming(runs)
            : Upcoming(known, isByMachineClock: true);
      case RunByHand() || RunOnEvent():
        return const Upcoming([]);
      case RunOtherwise():
        return Upcoming(known);
    }
  }

  final List<NextRun> runs;

  /// Only the machine knows the runs after the first one.
  final bool isByMachineClock;
}
