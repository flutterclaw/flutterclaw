import 'package:fc_client/fc_client.dart';

import '../../words/words.dart';

/// What a row says about the runs of a routine: when the next one is, and how
/// the last one went when that was not as it should be.
String? routineFacts(Words words, When when, Routine routine, DateTime now) {
  final first = routine.lastResult == RoutineResult.running
      ? words.routinesRunning
      : !routine.isEnabled || routine.isDone || routine.timing is RunByHand
      ? null
      : routine.triggerNews?.problem != null
      ? words.routinesNoticesNothing
      : _wait(words, routine, now) ??
            _rowTime(words, when, routine.nextRunAt, now);
  // That it worked is what one expects: only the rest is worth a word.
  final last = switch (routine.lastResult) {
    RoutineResult.failed => words.routinesLastFailed,
    RoutineResult.notSent => words.routinesLastNotSent,
    RoutineResult.skipped => words.routinesLastSkipped,
    RoutineResult.stopped => words.routinesLastStopped,
    RoutineResult.ok || RoutineResult.running || null => null,
  };
  final unread = routine.unreadCount == 0
      ? null
      : words.routinesNewResults(routine.unreadCount);
  final said = [?first, ?last, ?unread];
  return said.isEmpty ? null : said.reduce(words.routinesFacts);
}

String? _wait(Words words, Routine routine, DateTime now) =>
    switch (waitOf(routine, now)) {
      final wait? => words.waiting(wait),
      null => null,
    };

/// What holds [routine] back at [now]. Null when nothing does.
RoutineWait? waitOf(Routine routine, DateTime now) {
  final next = routine.nextRunAt;
  final isDue = next == null || !next.isAfter(now);
  return isDue && routine.isEnabled && !routine.isDone
      ? routine.waitingFor
      : null;
}

extension WaitWords on Words {
  /// "Waits for the battery".
  String waiting(RoutineWait wait) => switch (wait.kind) {
    RoutineWaitKind.emptyBattery => routinesWaitBattery,
    RoutineWaitKind.overheated => routinesWaitHeat,
    RoutineWaitKind.offline => routinesWaitNetwork,
    RoutineWaitKind.busy => routinesWaitBusy,
    RoutineWaitKind.offHours => routinesWaitHours,
    RoutineWaitKind.other => routinesWaitOther(wait.text),
  };

  /// The same with when it will end, for its own page.
  String waitingMore(RoutineWait wait) => switch (wait.kind) {
    RoutineWaitKind.emptyBattery => routinesWaitBatteryMore,
    RoutineWaitKind.overheated => routinesWaitHeatMore,
    RoutineWaitKind.offline => routinesWaitNetworkMore,
    _ => '${waiting(wait)}.',
  };
}

/// "In 40 minutes", "Tomorrow, 7:30". Null when it is not known.
String? _rowTime(Words words, When when, DateTime? at, DateTime now) {
  if (at == null) return null;
  final wait = at.difference(now);
  if (wait <= Duration.zero) return words.routinesDue;
  if (wait >= const Duration(hours: 1)) return when.full(at);
  return words.routinesIn(_minutes(wait));
}

/// "Next in 40 minutes", "Next: Tomorrow, 7:30". Null when it is not known.
String? nextRunWords(Words words, When when, DateTime? at, DateTime now) {
  if (at == null) return null;
  final wait = at.difference(now);
  if (wait <= Duration.zero) return words.routinesDue;
  if (wait >= const Duration(hours: 1)) {
    return words.routinesNext(when.within.full(at));
  }
  return words.routinesSoon(_minutes(wait));
}

/// Rounded up, so that "in 1 minute" lasts until it is due.
int _minutes(Duration wait) => (wait.inSeconds / 60).ceil();

/// How long [nextRunWords] stays true for [at], or null when time does not
/// change it.
Duration? staleAfter(DateTime? at, DateTime now) {
  if (at == null) return null;
  final wait = at.difference(now);
  if (wait <= Duration.zero) return null;
  if (wait >= const Duration(hours: 1)) return wait - const Duration(hours: 1);
  final seconds = wait.inSeconds % 60;
  return Duration(seconds: seconds == 0 ? 60 : seconds);
}
