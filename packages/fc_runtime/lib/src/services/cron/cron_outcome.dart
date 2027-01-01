import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import 'cron_result.dart';
import 'cron_trouble.dart';

/// Regular runs that fail one after the other before a job is paused.
const int maxCronFailures = 5;

/// Waiting times after the first, second and third time the same work has
/// failed. After that the job waits for its next regular time.
const List<Duration> cronRetryDelays = [
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 30),
];

/// How often work that no regular run would do again is tried after that, while
/// the provider has no answer for anybody. Without a connection that costs
/// nothing, and it ends when there is one.
const Duration _slowRetry = Duration(hours: 1);
const Duration _slowRetryOffline = Duration(minutes: 30);

/// How long it is tried when there is a connection.
const Duration _patience = Duration(days: 1);

/// The longest a provider is left alone because it wants to be. Some say when a
/// month is over, and the user may have got more credit by then.
const Duration maxCronHold = Duration(days: 1);

/// What the end of a run means for its job.
typedef CronSettlement = ({
  CronJob job,

  /// Regular runs in a row that have failed.
  int streak,
  String? pauseReason,

  /// Whether the same work is done again, before or instead of the regular time.
  bool isRetry,

  /// Null when nothing is wrong any more.
  CronTrouble? trouble,
});

/// Settles [run] of [job].
///
/// [streak] counts the regular runs that failed in a row before this one. Below
/// zero it counts those that only got no answer from a provider: however long
/// that lasts, the job is right, and the next failure of another kind is the
/// first one. Another try of the same work does not count.
///
/// [CronJob.nextRunAt] of [job] is the next regular time, which was stored when
/// the run began. [hasEvents] tells that the run was about something that
/// happened, which no later run would hear of. [doneIn] is the chat of the run
/// if something in it is done and must not be done again.
CronSettlement settleJob(
  CronJob job,
  CronRun run,
  CronResult result, {
  required int streak,
  required DateTime now,
  CronTrouble? trouble,
  bool hasEvents = false,
  bool hasOtherTask = false,
  String? doneIn,
  Phrases say = const Phrases(),
}) {
  final summary = job.copyWith(
    lastRunAt: run.startedAt ?? run.scheduledFor,
    lastStatus: result.status,
    lastError: result.error,
    lastSessionId: run.sessionId ?? job.lastSessionId,
  );
  // A run the user started by hand says something about the job, but does not
  // change its schedule.
  if (run.isManual) {
    final regular = trouble?.regularAt;
    final isWaiting = trouble?.isWaiting ?? false;
    // What was going to be tried again is done now. What happened is not: the
    // user's run was not told of it. Nor is a task that came meanwhile.
    final isDone =
        result.isSuccess &&
        isWaiting &&
        !hasOtherTask &&
        job.schedule is! RunWhen;
    return (
      job: !isDone || job.state != CronJobState.active
          ? summary
          : regular != null
          ? summary.copyWith(nextRunAt: regular)
          // It was the only date, or the last one.
          : summary.copyWith(state: CronJobState.completed, nextRunAt: null),
      streak: result.isSuccess ? 0 : streak,
      pauseReason: null,
      isRetry: false,
      trouble: result.isSuccess && (isDone || !isWaiting) ? null : trouble,
    );
  }
  // Something can always happen again.
  final goesOn = job.nextRunAt != null || job.schedule is RunWhen;

  if (result.isSuccess) {
    final count = job.runCount + 1;
    final hasEnded =
        job.repeatLimit != null && count >= job.repeatLimit! || !goesOn;
    return (
      job: hasEnded && job.state == CronJobState.active
          ? summary.copyWith(
              runCount: count,
              state: CronJobState.completed,
              nextRunAt: null,
            )
          : summary.copyWith(runCount: count),
      streak: 0,
      pauseReason: null,
      isRetry: false,
      trouble: null,
    );
  }

  if (!result.isFailure) {
    // It was stopped, so nobody knows whether the task is done.
    final isLost = !goesOn && job.state == CronJobState.active;
    return (
      job: isLost ? summary.copyWith(state: CronJobState.paused) : summary,
      streak: streak,
      pauseReason: isLost
          ? say('Paused, because it was interrupted and has no other date.')
          : null,
      isRetry: false,
      trouble: null,
    );
  }

  final isAgain = trouble?.isTriedAgainBy(run, job.schedule) ?? false;
  final tries = isAgain ? trouble!.tries + 1 : 1;
  final workSince = isAgain ? trouble!.workSince : now;
  final count = result.isOutage
      ? (streak < 0 ? streak - 1 : -1)
      : streak < 0
      ? 1
      : isAgain && streak > 0
      ? streak
      : streak + 1;
  CronTrouble remembered({bool isWaiting = false, DateTime? heldUntil}) =>
      CronTrouble(
        since: trouble?.since ?? now,
        workSince: workSince,
        tries: tries,
        isWaiting: isWaiting,
        regularAt: job.nextRunAt,
        heldUntil: heldUntil,
        sessionId: isWaiting ? doneIn : null,
        told: trouble?.told,
        isOutageTold: trouble?.isOutageTold ?? false,
      );
  if (job.state != CronJobState.active) {
    return (
      job: summary,
      streak: count,
      pauseReason: null,
      isRetry: false,
      trouble: remembered(),
    );
  }

  final regular = job.nextRunAt;
  final heldUntil = switch (result.retryAfter) {
    final wait? => now.add(wait < maxCronHold ? wait : maxCronHold),
    null => null,
  };
  final delay = _delayAfter(
    tries,
    result,
    isOnlyChance: hasEvents || !goesOn,
    isPatient: now.difference(workSince) < _patience,
    isOffline: result.isConnection && !hasEvents,
  );
  final retryAt = delay == null ? null : _later(now.add(delay), heldUntil);
  // What happened is looked at with the next look, whichever comes first. For
  // the others the regular time does the work of its own day.
  final isRetry =
      retryAt != null &&
      (regular == null || job.schedule is RunWhen || retryAt.isBefore(regular));
  final pauseReason = count >= maxCronFailures && !isRetry
      ? say('Paused, because it failed {count} times in a row.', {
          'count': maxCronFailures,
        })
      : retryAt == null && !goesOn
      ? say('Paused, because it failed and has no other date.')
      : null;
  if (pauseReason != null) {
    return (
      job: summary.copyWith(state: CronJobState.paused, nextRunAt: null),
      streak: count,
      pauseReason: pauseReason,
      isRetry: false,
      trouble: null,
    );
  }
  // To ask before that time would only use up more of what there is too little
  // of.
  final next = isRetry && (regular == null || retryAt.isBefore(regular))
      ? retryAt
      : regular;
  return (
    job: summary.copyWith(
      nextRunAt: next == null ? null : _later(next, heldUntil),
    ),
    streak: count,
    pauseReason: null,
    isRetry: isRetry,
    trouble: remembered(isWaiting: isRetry, heldUntil: heldUntil),
  );
}

/// How long to wait after the same work has failed [tries] times, or null when
/// it is not tried again.
Duration? _delayAfter(
  int tries,
  CronResult result, {
  required bool isOnlyChance,
  required bool isPatient,
  required bool isOffline,
}) {
  if (!result.canRetry) return null;
  if (tries <= cronRetryDelays.length) return cronRetryDelays[tries - 1];
  if (!isOnlyChance || !result.isOutage) return null;
  if (isOffline) return _slowRetryOffline;
  return isPatient || result.isConnection ? _slowRetry : null;
}

DateTime _later(DateTime one, DateTime? other) =>
    other != null && other.isAfter(one) ? other : one;
