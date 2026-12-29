import 'dart:math' show min;

import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import 'cron_run_watch.dart';

/// Failures in a row after which a job is paused.
const int maxCronFailures = 5;

/// Waiting times after the first, second and third failure in a row. After
/// that the job waits for its next regular time.
const List<Duration> cronRetryDelays = [
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 30),
];

/// What the end of a run means for its job. [streak] counts failures in a row
/// before this run. Below zero it counts those that only had no connection:
/// however long that lasts, the job is right, and the next failure of another
/// kind is the first one.
///
/// [CronJob.nextRunAt] of [job] is the next regular time, which was stored when
/// the run began.
///
/// [isRetry] in the result tells that the same work is done again.
({CronJob job, int streak, String? pauseReason, bool isRetry}) settleJob(
  CronJob job,
  CronRun run,
  CronResult result, {
  required int streak,
  required DateTime now,
  Phrases say = const Phrases(),
}) {
  final summary = job.copyWith(
    lastRunAt: run.startedAt ?? run.scheduledFor,
    lastStatus: result.status,
    lastError: result.error,
    lastSessionId: run.sessionId ?? job.lastSessionId,
  );
  final failures = result.isSuccess ? 0 : streak;
  // A run the user started by hand says something about the job, but does not
  // change its schedule.
  if (run.isManual) {
    return (job: summary, streak: failures, pauseReason: null, isRetry: false);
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
      streak: failures,
      pauseReason: null,
      isRetry: false,
    );
  }

  if (!result.isFailure) {
    // It was stopped, so nobody knows whether the task is done.
    final isLost = !goesOn && job.state == CronJobState.active;
    return (
      job: isLost ? summary.copyWith(state: CronJobState.paused) : summary,
      streak: failures,
      pauseReason: isLost
          ? say('Paused, because it was interrupted and has no other date.')
          : null,
      isRetry: false,
    );
  }

  // A network without the internet looks like one.
  final isConnection = result.isConnection;
  final count = isConnection
      ? (streak < 0 ? streak - 1 : -1)
      : (streak < 0 ? 1 : streak + 1);
  if (job.state != CronJobState.active) {
    return (job: summary, streak: count, pauseReason: null, isRetry: false);
  }
  // The only date of a job is tried until there is a connection.
  final isOnlyDate = isConnection && !goesOn;
  final attempt = min(count.abs(), cronRetryDelays.length);
  final retryAt = result.canRetry && (attempt == count.abs() || isOnlyDate)
      ? now.add(cronRetryDelays[attempt - 1])
      : null;
  final pauseReason = count >= maxCronFailures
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
    );
  }
  final isRetryFirst =
      retryAt != null &&
      (job.nextRunAt == null || retryAt.isBefore(job.nextRunAt!));
  return (
    job: isRetryFirst ? summary.copyWith(nextRunAt: retryAt) : summary,
    streak: count,
    pauseReason: null,
    isRetry: retryAt != null,
  );
}
