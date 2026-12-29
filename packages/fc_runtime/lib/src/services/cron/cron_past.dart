import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../kernel/kernel.dart';
import 'cron_run_watch.dart';
import 'cron_trigger_host.dart';
import 'schedule_times.dart';

/// Leaves out what was due in a copy: it may have run where the copy was made.
/// [onEvent] does it for a job that waits for something to happen.
void skipPast(
  Kernel kernel,
  CronTriggerHost host, {
  required void Function(CronJob job, String reason) onEvent,
}) {
  final now = kernel.now;
  final reason = kernel.say(
    'It was due before the backup was restored, and may have run already.',
  );
  final cron = kernel.store.cron;
  for (final job in cron.due(now)) {
    if (job.schedule is RunWhen) {
      onEvent(job, reason);
      continue;
    }
    DateTime? next;
    try {
      next = host.nextTime(job);
    } on FormatException {
      // It is paused with the reason below.
    }
    if (next == null) {
      host.pause(job, reason);
      continue;
    }
    kernel.store.transaction(() {
      cron.save(job.copyWith(nextRunAt: next));
      final due = job.nextRunAt!;
      final run = cron.beginRun(
        id: randomHex(8),
        jobId: job.id,
        requestId: 'at:${due.millisecondsSinceEpoch}',
        scheduledFor: due,
        now: now,
      );
      if (run == null) return;
      cron.endRun(run.id, status: CronResult.missed, now: now, error: reason);
    });
  }
}

/// Whether catching up would only double the run that is about to come: a phone
/// that is turned on at 8:55 should not send the 9:00 report twice.
bool comesSoon(
  ScheduleTimes times,
  CronJob job,
  DateTime due,
  DateTime now,
  DateTime next,
) {
  final wait = next.difference(now);
  if (wait > const Duration(minutes: 15) || now.difference(due) <= wait) {
    return false;
  }
  final following = times.next(
    job.schedule,
    after: next,
    anchor: job.createdAt,
  );
  return following != null && wait * 4 <= following.difference(next);
}
