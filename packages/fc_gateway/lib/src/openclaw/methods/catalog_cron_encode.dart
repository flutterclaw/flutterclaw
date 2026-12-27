import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The status words of the reference for a run of the runtime.
String cronStatusOf(String status) => switch (status) {
  'ok' => 'ok',
  'missed' => 'skipped',
  _ => 'error',
};

/// A minute that comes on a 29th of February only. OpenClaw has no job without a
/// time: one that runs only when somebody starts it is a disabled one for then.
const String byHandExpression = '59 23 29 2 *';

JsonMap _schedule(CronJob job) => switch (job.schedule) {
  RunByHand() => {'kind': 'cron', 'expr': byHandExpression},
  RunOnce(:final at) => {'kind': 'at', 'at': at.toUtc().toIso8601String()},
  RunEvery(:final interval) => {
    'kind': 'every',
    'everyMs': interval.inMilliseconds,
    'anchorMs': job.createdAt.millisecondsSinceEpoch,
  },
  RunOnCron(:final expression, :final timeZone) => withoutNulls({
    'kind': 'cron',
    'expr': expression,
    'tz': timeZone,
  }),
};

/// Whether [job] starts by itself.
bool isCronJobEnabled(CronJob job) =>
    job.state == CronJobState.active && job.schedule is! RunByHand;

/// A routine as a `CronJob` of the reference.
JsonMap cronJobView(CronJob job) {
  final next = job.nextRunAt?.millisecondsSinceEpoch;
  final last = job.lastStatus;
  return withoutNulls({
    'id': job.id,
    'agentId': job.agentId,
    'name': job.name,
    'enabled': isCronJobEnabled(job),
    'createdAtMs': job.createdAt.millisecondsSinceEpoch,
    'updatedAtMs': (job.lastRunAt ?? job.createdAt).millisecondsSinceEpoch,
    'configRevision': '${job.revision}',
    'schedule': _schedule(job),
    'sessionTarget': 'isolated',
    'wakeMode': 'now',
    'payload': withoutNulls({
      'kind': 'agentTurn',
      'message': job.prompt,
      'model': job.model?.toString(),
      'thinking': job.effort?.name,
    }),
    'delivery': switch (job.deliver) {
      null => {'mode': 'none'},
      final target => withoutNulls({
        'mode': 'announce',
        'channel': target.channel,
        'to': target.chatId,
        'threadId': target.threadId,
      }),
    },
    'state': withoutNulls({
      'nextRunAtMs': next,
      'lastRunAtMs': job.lastRunAt?.millisecondsSinceEpoch,
      'lastRunStatus': last == null ? null : cronStatusOf(last),
      'lastStatus': last == null ? null : cronStatusOf(last),
      'lastError': job.lastError,
    }),
    'nextRunAtMs': next,
  });
}

/// One line of the run history.
JsonMap cronRunView(CronRun run, {String? sessionKey}) {
  final started = run.startedAt ?? run.scheduledFor;
  final ended = run.endedAt;
  return withoutNulls({
    'ts': (ended ?? started).millisecondsSinceEpoch,
    'jobId': run.jobId,
    'runId': run.id,
    // The reference only lists runs that are over; one that still works has
    // no status yet.
    'action': ended == null ? 'started' : 'finished',
    'status': ended == null ? null : cronStatusOf(run.status),
    'error': run.error,
    'summary': run.summary,
    'sessionId': run.sessionId,
    'sessionKey': sessionKey,
    'runAtMs': started.millisecondsSinceEpoch,
    'durationMs': ended?.difference(started).inMilliseconds,
  });
}
