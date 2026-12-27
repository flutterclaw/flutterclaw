import '../../api/cron.dart';
import '../../kernel/kernel.dart';
import 'schedule_times.dart';

/// How far a stored time may lie behind the regular one before it is taken for
/// a sign that the clock was wrong.
const Duration _slack = Duration(minutes: 1);

/// Brings jobs back that were planned by a clock that was ahead: each would
/// wait for a date that is far away now. Returns the jobs that moved.
List<CronJob> correctForClock(Kernel kernel) {
  final now = kernel.now;
  final times = ScheduleTimes(phoneZone: kernel.host.status.timeZone);
  final moved = <CronJob>[];
  for (final job in kernel.store.cron.jobs()) {
    final planned = job.nextRunAt;
    if (job.state != CronJobState.active ||
        planned == null ||
        job.schedule is RunOnce) {
      continue;
    }
    final DateTime? regular;
    try {
      regular = times.next(job.schedule, after: now, anchor: job.createdAt);
    } on FormatException {
      // The job is paused with the reason when it is due.
      continue;
    }
    // A retry is always earlier than the regular time, so it stays.
    if (regular != null && planned.difference(regular) > _slack) {
      final corrected = job.copyWith(nextRunAt: regular);
      kernel.store.cron.save(corrected);
      moved.add(corrected);
    }
  }
  return moved;
}
