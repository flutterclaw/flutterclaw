import '../../api/cron.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../store/cron_event_store.dart';
import '../../tools/text_window.dart';
import 'cron_prompt.dart' show maxEventText;
import 'cron_record.dart';

/// How many routines may set each other off in a row: each because the one
/// before ended, or because it changed a file that the next one watches.
const int maxCronDepth = 5;

/// What may wait for one routine.
const int maxWaitingEvents = 100;

/// Refuses that a routine of [agentId] waits for [trigger]: without the other
/// one, in a circle, or at the end of too long a chain. [jobId] is null for a
/// routine that is not stored yet.
void checkChain(
  Kernel kernel,
  RoutineEnded trigger, {
  required String agentId,
  String? jobId,
}) {
  final cron = kernel.store.cron;
  final first = cron.find(trigger.jobId);
  if (first == null || first.agentId != agentId) {
    throw invalid(
      'schedule',
      'This agent has no routine "${trigger.jobId}" to wait for.',
    );
  }
  // The routines before this one, nearest first. One more than there may be is
  // enough to know.
  final before = <CronJob>[];
  for (CronJob? job = first; job != null;) {
    if (job.id == jobId) {
      throw invalid('schedule', 'These routines would wait for each other.');
    }
    before.add(job);
    job = switch (job.schedule) {
      RunWhen(trigger: RoutineEnded(jobId: final id))
          when before.length <= maxCronDepth =>
        cron.find(id),
      _ => null,
    };
  }
  final after = jobId == null ? 0 : _lengthAfter(cron.jobs(), jobId);
  if (before.length + after > maxCronDepth) {
    throw invalid(
      'schedule',
      'No more than $maxCronDepth routines can follow one another.',
    );
  }
}

/// How many routines follow [jobId] one after another at most.
int _lengthAfter(List<CronJob> jobs, String jobId, {int depth = 0}) {
  if (depth > maxCronDepth) return 0;
  var longest = 0;
  for (final job in jobs) {
    if (job.schedule case RunWhen(trigger: RoutineEnded(jobId: final id))
        when id == jobId) {
      final length = 1 + _lengthAfter(jobs, job.id, depth: depth + 1);
      if (length > longest) longest = length;
    }
  }
  return longest;
}

/// Stores the [answer] of [run] for the routines that wait for the end of
/// [job], which are due at once. Belongs into the transaction that stores the
/// end, so that a chain breaks nowhere.
void tellFollowers(Kernel kernel, CronJob job, CronRun run, String answer) {
  final store = kernel.store;
  int? depth;
  for (final next in store.cron.jobs(agentId: job.agentId)) {
    if (next
        case CronJob(
          state: CronJobState.active,
          schedule: RunWhen(trigger: RoutineEnded(:final jobId)),
        )
        when jobId == job.id) {
      if (store.cronEvents.waitingCount(next.id) >= maxWaitingEvents) continue;
      final text = answer.trim();
      final event = CronEvent(
        key: 'run:${run.id}',
        at: kernel.now,
        source: 'routine',
        headline: text.isEmpty
            ? 'The routine "${job.name}" ended. It had nothing to tell.'
            : 'The routine "${job.name}" ended with this answer:',
        content: text,
        depth: (depth ??= store.cron.depthOf(run.id)) + 1,
      );
      if (store.cronEvents.add(next.id, readableEvent(kernel, next, event))) {
        store.cronEvents.noteChange(next.id, event.at);
        store.cron.save(planWaiting(kernel, next));
      }
    }
  }
}

/// [event] with as much of its text as the next run of [job] can still show.
/// Whoever sends it must not fill the phone with more.
CronEvent readableEvent(Kernel kernel, CronJob job, CronEvent event) {
  final room = maxEventText - kernel.store.cronEvents.waitingLength(job.id);
  if (event.content.length <= room) return event;
  return event.withContent(
    room <= 1 ? '' : '${safeHead(event.content, room - 1)}…',
  );
}

/// Why nothing can come of [trigger] any more, or null.
String? brokenChain(Kernel kernel, RoutineEnded trigger) =>
    switch (kernel.store.cron.find(trigger.jobId)?.state) {
      CronJobState.active => null,
      null => kernel.say('The routine it waits for does not exist any more.'),
      _ => kernel.say('The routine it waits for does not run at the moment.'),
    };
