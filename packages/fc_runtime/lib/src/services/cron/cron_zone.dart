import '../../api/cron.dart';
import '../../kernel/kernel.dart';
import 'schedule_times.dart';

const String _zoneKey = 'cron.time_zone';

/// Moves jobs and reminders without a zone of their own when the phone is in another one, so
/// that they keep their time on the clock. Also notices a journey that
/// happened while the app was closed. Returns whether the zone was new.
bool rescheduleForZone(Kernel kernel) {
  final zone = kernel.host.status.timeZone;
  final meta = kernel.store.meta;
  final known = meta.read(_zoneKey);
  if (zone == null || known == zone) return false;
  final now = kernel.now;
  final times = ScheduleTimes(phoneZone: zone);
  final cron = kernel.store.cron;
  kernel.store.transaction(() {
    meta.write(_zoneKey, zone);
    // A zone the phone tells for the first time counts as well: what was
    // planned before was planned in UTC.
    for (final job in cron.jobs()) {
      final next = job.nextRunAt;
      // What is due already stays due.
      if (job.schedule case RunOnCron(timeZone: null)
          when job.state == CronJobState.active &&
              next != null &&
              next.isAfter(now)) {
        cron.save(
          job.copyWith(
            nextRunAt: times.next(
              job.schedule,
              after: now,
              anchor: job.createdAt,
            ),
          ),
        );
      }
    }
    final reminders = kernel.store.chatReminders;
    for (final reminder in reminders.all()) {
      if (reminder.schedule case RunOnCron(timeZone: null)
          when reminder.nextAt.isAfter(now)) {
        final next = times.next(
          reminder.schedule,
          after: now,
          anchor: reminder.createdAt,
        );
        if (next != null) reminders.save(reminder.comingAt(next));
      }
    }
  });
  return true;
}
