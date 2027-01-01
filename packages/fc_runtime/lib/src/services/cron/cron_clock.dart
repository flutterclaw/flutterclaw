import '../../api/cron.dart';
import '../../kernel/kernel.dart';
import 'cron_outcome.dart';
import 'cron_trouble.dart';

/// How far a stored time may lie behind the regular one before it is taken for
/// a sign that the clock was wrong.
const Duration _slack = Duration(minutes: 1);

/// Whether something that is [planned] would have come at [regular], were it not
/// for a clock that was ahead.
bool isPlannedTooLate(DateTime planned, DateTime? regular) =>
    regular != null && planned.difference(regular) > _slack;

/// Brings jobs back that were planned by a clock that was ahead: each would
/// wait for a date that is far away now. [next] tells the regular time, as it is
/// planned after a run. Returns the jobs that moved.
List<CronJob> correctForClock(
  Kernel kernel, {
  required DateTime? Function(CronJob job, {required DateTime after}) next,
}) {
  final now = kernel.now;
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
      regular = next(job, after: now);
    } on FormatException {
      // The job is paused with the reason when it is due.
      continue;
    }
    // Another try comes before the regular time, so it stays. So does a start
    // that waits for a provider.
    if (isPlannedTooLate(planned, regular) && !_isHeld(kernel, job, planned)) {
      final corrected = job.copyWith(nextRunAt: regular);
      kernel.store.cron.save(corrected);
      moved.add(corrected);
    }
  }
  return moved;
}

/// Whether [job] starts only at [planned] because its provider wants to be left
/// alone until then. No longer than that lasts at most: a clock that was ahead
/// can be behind it too.
bool _isHeld(Kernel kernel, CronJob job, DateTime planned) {
  final held = CronTrouble.of(kernel, job.id)?.heldUntil;
  return held != null &&
      held.difference(planned).abs() < _slack &&
      planned.difference(kernel.now) <= maxCronHold + _slack;
}
