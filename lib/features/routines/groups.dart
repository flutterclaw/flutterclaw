import 'package:fc_client/fc_client.dart';

/// A routine and the machine it is on.
final class RoutineEntry {
  const RoutineEntry(this.machine, this.routine);

  final Machine machine;
  final Routine routine;

  /// Unique among all machines.
  String get key => '${routine.machineId}/${routine.agentId}/${routine.id}';
}

/// The routines of the list, by what the user wants to know first.
final class RoutineGroups {
  const RoutineGroups._(
    this.attention,
    this.scheduled,
    this.byHand,
    this.paused,
    this.finished,
  );

  factory RoutineGroups.of(Iterable<RoutineEntry> entries) {
    final attention = <RoutineEntry>[];
    final scheduled = <RoutineEntry>[];
    final byHand = <RoutineEntry>[];
    final paused = <RoutineEntry>[];
    final finished = <RoutineEntry>[];
    for (final entry in entries) {
      final routine = entry.routine;
      final hasFailed =
          routine.lastResult == RoutineResult.failed ||
          routine.lastResult == RoutineResult.notSent;
      if (routine.isDone) {
        finished.add(entry);
      } else if (routine.timing is RunByHand) {
        byHand.add(entry);
      } else if (!routine.isEnabled) {
        // It may have been paused because it failed again and again. Once the
        // user has seen that, it is one of those that are turned off.
        final isNews = hasFailed && routine.unreadCount > 0;
        (isNews ? attention : paused).add(entry);
      } else if (hasFailed) {
        attention.add(entry);
      } else {
        scheduled.add(entry);
      }
    }
    attention.sort(_latestFirst);
    scheduled.sort(_soonestFirst);
    byHand.sort(_byName);
    paused.sort(_byName);
    finished.sort(_latestFirst);
    return RoutineGroups._(attention, scheduled, byHand, paused, finished);
  }

  /// The last run failed or its result was not sent, and it is switched on or
  /// nobody has seen that yet.
  final List<RoutineEntry> attention;

  /// The next one first.
  final List<RoutineEntry> scheduled;

  /// Those that only the user starts.
  final List<RoutineEntry> byHand;
  final List<RoutineEntry> paused;

  /// Ran for the last time, the latest first.
  final List<RoutineEntry> finished;

  bool get isEmpty =>
      attention.isEmpty &&
      scheduled.isEmpty &&
      byHand.isEmpty &&
      paused.isEmpty &&
      finished.isEmpty;

  static int _byName(RoutineEntry a, RoutineEntry b) {
    final name = a.routine.name.toLowerCase().compareTo(
      b.routine.name.toLowerCase(),
    );
    return name != 0 ? name : a.key.compareTo(b.key);
  }

  static int _soonestFirst(RoutineEntry a, RoutineEntry b) =>
      switch ((a.routine.nextRunAt, b.routine.nextRunAt)) {
        (final first?, final second?) when !first.isAtSameMomentAs(second) =>
          first.compareTo(second),
        (_?, null) => -1,
        (null, _?) => 1,
        _ => _byName(a, b),
      };

  static int _latestFirst(RoutineEntry a, RoutineEntry b) =>
      switch ((a.routine.lastRunAt, b.routine.lastRunAt)) {
        (final first?, final second?) when !first.isAtSameMomentAs(second) =>
          second.compareTo(first),
        (_?, null) => -1,
        (null, _?) => 1,
        _ => _byName(a, b),
      };
}
