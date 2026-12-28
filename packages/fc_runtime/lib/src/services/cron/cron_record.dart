import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../shared/text.dart';
import 'cron_notices.dart';
import 'cron_outcome.dart';
import 'cron_run_watch.dart';

/// Stores the end of [run] and what follows from it for [job]: failures in a
/// row, a pause, and whether there is something to read. `tell` informs the
/// user, once the change is announced.
({CronJob saved, void Function() tell}) recordCronRun(
  Kernel kernel,
  CronJob job,
  CronRun run,
  CronResult result,
) {
  final cron = kernel.store.cron;
  final now = kernel.now;
  final settled = settleJob(
    job,
    run,
    result,
    streak: cron.failureStreak(job.id),
    now: now,
    say: kernel.say,
  );
  final summary = shorten(result.text.trim(), 500);
  // An answer that goes to a chat is read there.
  final isForApp = result.status == CronResult.ok && job.deliver == null;
  final saved = kernel.store.transaction(() {
    if (result.isFailure || result.isSuccess) cron.forgetFailures(job.id);
    cron
      ..endRun(
        run.id,
        status: result.status,
        now: now,
        summary: summary.isEmpty ? null : summary,
        error: result.error,
        isUnread: result.isFailure || isForApp,
      )
      ..setFailureStreak(job.id, settled.streak);
    return cron.save(settled.job);
  });
  return (
    saved: saved,
    tell: () {
      if (settled.pauseReason case final reason?) {
        tellCronFailure(kernel, saved, joinSentences([reason, ?result.error]));
      } else if (isForApp) {
        showCronNotice(kernel, NoticeKind.routine, saved, summary);
      }
    },
  );
}
