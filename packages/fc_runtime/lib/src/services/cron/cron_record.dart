import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../../tools/policy/missing_permissions.dart';
import '../shared/text.dart';
import 'cron_chain.dart';
import 'cron_news.dart';
import 'cron_notices.dart';
import 'cron_outcome.dart';
import 'cron_progress.dart';
import 'cron_result.dart';
import 'cron_trouble.dart';
import 'earlier_runs.dart';
import 'unsent_answers.dart';

/// How long to wait for more after something happened: a file is written in
/// several steps, and people send several messages for one thought.
const Duration cronGathering = Duration(seconds: 30);

/// [job] with a time to take up what happened and waits, if there is anything.
CronJob planWaiting(Kernel kernel, CronJob job) {
  if (job.schedule is! RunWhen ||
      job.state != CronJobState.active ||
      kernel.store.cronEvents.waitingCount(job.id) == 0) {
    return job;
  }
  final at = kernel.now.add(switch (job.schedule) {
    // Nothing more follows, and iOS gives half a minute to an app that it woke
    // for a place.
    RunWhen(trigger: PlaceCrossed() || ChargerConnected() || RoutineEnded()) =>
      Duration.zero,
    _ => cronGathering,
  });
  final planned = job.nextRunAt;
  return planned != null && planned.isBefore(at)
      ? job
      : job.copyWith(nextRunAt: at);
}

/// Stores the end of [run] and what follows from it for [job]: failures in a
/// row, a pause, whether there is something to read, and what a chat has to hear
/// of it. `tell` informs the user of the phone, once the change is announced.
({CronJob saved, void Function() tell}) recordCronRun(
  Kernel kernel,
  CronJob job,
  CronRun run,
  CronResult result,
) {
  final cron = kernel.store.cron;
  final now = kernel.now;
  final before = CronTrouble.of(kernel, job.id);
  final sessionId = run.sessionId;
  final isDoneInPart =
      result.canRetry &&
      !run.isManual &&
      sessionId != null &&
      hasDoneSomething(kernel, job, sessionId);
  final hasOtherTask = hasOtherTaskSince(kernel, run);
  final settled = settleJob(
    job,
    run,
    isDoneInPart && result.isTooLong ? result.notAgain : result,
    streak: cron.failureStreak(job.id),
    now: now,
    trouble: before,
    hasEvents: kernel.store.cronEvents.ofRun(run.id).isNotEmpty,
    hasOtherTask: hasOtherTask,
    // The old chat knows only the old task, and has the old permissions.
    doneIn: isDoneInPart && !hasOtherTask ? sessionId : null,
    say: kernel.say,
  );
  final summary = shorten(
    (result.status == CronResult.silent ? result.heldBack : result.text).trim(),
    500,
  );
  // An answer that goes to a chat is read there.
  final isForApp = result.status == CronResult.ok && job.deliver == null;
  // Unless that chat was quicker to refuse it than the run to end.
  final isUnsent =
      result.status == CronResult.ok &&
      sessionId != null &&
      (UnsentAnswers.read(
            kernel,
            sessionId,
            since: run.startedAt ?? run.scheduledFor,
          )?.hasFailed ??
          false);
  final news = CronNews.of(kernel, job, run, result, settled);
  var missing = const <String>[];
  final saved = kernel.store.transaction(() {
    if (result.isFailure || result.isSuccess) cron.forgetFailures(job.id);
    cron
      ..endRun(
        run.id,
        status: result.status,
        now: now,
        summary: summary.isEmpty ? null : summary,
        error: result.error,
        isUnread: result.isFailure || result.isCutOff || isForApp || isUnsent,
        hasTold: EarlierRuns.hasTold(kernel, run, result.status),
      )
      ..setFailureStreak(job.id, settled.streak);
    if (result.status == CronResult.interrupted && !result.isCutOff) {
      kernel.store.askedRuns.keepQuiet(run.id);
    }
    if (settled.isRetry) kernel.store.cronEvents.giveBack(run.id);
    if (result.isSuccess) tellFollowers(kernel, job, run, result.text);
    final saved = cron.save(
      settled.isRetry
          ? settled.job
          : _notBefore(
              settled.trouble?.heldUntil,
              planWaiting(kernel, settled.job),
            ),
    );
    news.send(kernel, saved);
    CronTrouble.write(kernel, job.id, news.noted(settled.trouble));
    kernel.store.meta.write(otherTaskKeyOf(job.id), null);
    if (!settled.isRetry) {
      missing = MissingPermissions(kernel).takeNew(saved);
      if (missing.isNotEmpty) {
        if (missingMessage(kernel, saved, missing) case final message?) {
          kernel.deliveries.enqueueNow(message, sessionId: saved.lastSessionId);
        }
      }
    }
    return saved;
  });
  return (
    saved: saved,
    tell: () {
      if (isForApp) {
        showCronNotice(kernel, NoticeKind.routine, saved, summary);
      } else {
        news.show(kernel, saved);
      }
      if (missing.isNotEmpty) {
        showMissing(kernel, saved, missing);
        if (saved.deliver != null) kernel.deliveries.flush();
      }
    },
  );
}

/// [job] without a start before [held], when its provider has an answer again.
CronJob _notBefore(DateTime? held, CronJob job) =>
    held != null && (job.nextRunAt?.isBefore(held) ?? false)
    ? job.copyWith(nextRunAt: held)
    : job;
