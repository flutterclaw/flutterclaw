import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../encode/names.dart';
import '../../encode/session_rows.dart';
import 'wire_time.dart';

/// The words Hermes uses for the state of a job.
String cronState(CronJobState state) => switch (state) {
  CronJobState.active => 'scheduled',
  CronJobState.paused => 'paused',
  CronJobState.completed => 'completed',
};

/// The outcome of the last run; a silent run succeeded. One that somebody
/// stopped did not fail.
String? cronStatus(String? status) => switch (status) {
  null => null,
  'ok' || 'silent' => 'ok',
  'interrupted' => 'cancelled',
  _ => 'error',
};

/// How the last run went, and whether its result arrived. That it did not is a
/// status of its own in Hermes, because the work was good.
JsonMap lastResultView(ClawRuntime runtime, CronJob job) {
  final unsent = runtime.cron.lastUnsentOf(job);
  final hasFailed = unsent?.hasFailed ?? false;
  return {
    'last_status': hasFailed ? 'delivery_failed' : cronStatus(job.lastStatus),
    'last_delivery_error': hasFailed
        ? unsent!.reason ?? runtime.say('A message was not sent')
        : null,
    // Hermes names the targets here.
    'last_delivery_unverified': unsent?.status == DeliveryStatus.unknown
        ? [deliveryName(runtime, job.deliver)]
        : null,
    'last_delivery_queued': unsent?.status == DeliveryStatus.pending
        ? {
            deliveryName(runtime, job.deliver): {'status': 'queued'},
          }
        : null,
  };
}

/// A schedule in the words Hermes shows.
String scheduleDisplay(CronSchedule schedule) => switch (schedule) {
  RunOnce(:final at) => 'once at ${_minute(at)}',
  RunEvery(:final interval) => 'every ${interval.inMinutes}m',
  RunOnCron(:final expression) => expression,
  // Hermes has no such schedule. Clients show the words of a kind they do not
  // know, and send them back as they are.
  RunByHand() => 'manual',
  // Always in English: a client sends the words back, and they must still be
  // the same when the phone speaks another language by then.
  RunWhen(:final trigger) => describeTrigger(trigger, const Phrases()),
};

String _minute(DateTime at) =>
    at.toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ');

/// The zone a job is pinned to. Null follows the phone.
String? cronZone(CronSchedule schedule) =>
    schedule is RunOnCron ? schedule.timeZone : null;

JsonMap _schedule(CronSchedule schedule) => {
  ...switch (schedule) {
    RunOnce(:final at) => {'kind': 'once', 'run_at': isoTime(at)},
    RunEvery(:final interval) => {
      'kind': 'interval',
      'minutes': interval.inMinutes,
    },
    RunOnCron(:final expression) => {'kind': 'cron', 'expr': expression},
    RunByHand() => {'kind': 'manual'},
    RunWhen() => {'kind': 'event'},
  },
  'display': scheduleDisplay(schedule),
};

/// Where a job sends its result: `local` keeps it on the phone, and the name of
/// a messenger alone is the private chat of the owner.
String deliveryName(ClawRuntime runtime, DeliveryTarget? target) {
  if (target == null) return 'local';
  final DeliveryTarget(:channel, :chatId, :threadId) = target;
  if (threadId != null) return '$channel:$chatId:$threadId';
  return runtime.deliveries.ownersChat(channel)?.chatId == chatId
      ? channel
      : '$channel:$chatId';
}

/// The places clients offer for the result of a job.
List<JsonMap> deliveryTargetsView(ClawRuntime runtime) => [
  const {
    'id': 'local',
    'name': 'Local (save only)',
    'home_target_set': true,
    'home_env_var': null,
  },
  for (final channel in runtime.channels?.channels ?? const <ChannelView>[])
    if (channel.isConfigured && channel.isEnabled)
      {
        'id': channel.id,
        'name': channel.name,
        // Clients show the others too, as "needs a home channel".
        'home_target_set': runtime.deliveries.ownersChat(channel.id) != null,
        'home_env_var': null,
      },
];

/// A job as `/api/cron/jobs` returns it.
JsonMap cronJobView(ClawRuntime runtime, CronJob job) {
  final profile = job.agentId;
  final isPaused = job.state == CronJobState.paused;
  // One that began late may stand below one that was started by hand.
  final runs = runtime.cron.runs(job.id, limit: 5);
  final live = runs.where((run) => run.endedAt == null).firstOrNull;
  return {
    'id': job.id,
    'name': job.name,
    'prompt': job.prompt,
    'skills': job.skills,
    'skill': job.skills.firstOrNull,
    'model': job.model?.model,
    'provider': job.model?.provider,
    'base_url': null,
    'script': null,
    'no_agent': false,
    'context_from': null,
    'schedule': _schedule(job.schedule),
    'schedule_display': scheduleDisplay(job.schedule),
    'timezone': cronZone(job.schedule),
    // Ours: what the job waits for, and what is known about it.
    ...triggerView(runtime, job),
    'repeat': {'times': job.repeatLimit, 'completed': job.runCount},
    'enabled': job.state == CronJobState.active,
    'state': cronState(job.state),
    'paused_at': null,
    'paused_reason': isPaused ? job.lastError : null,
    // Ours: why a job that is due does not run yet.
    'waiting_reason': runtime.cron.waitingFor(job)?.words(runtime.say),
    // The same for programs.
    'waiting_kind': runtime.cron.waitingFor(job)?.token,
    // Ours: results nobody has read, and who set the job up or changed it last.
    'unread_count': job.unreadCount,
    'changed_by': job.lastChange?.label,
    'changed_at': isoTime(job.lastChange?.at),
    'created_at': isoTime(job.createdAt),
    'next_run_at': isoTime(job.nextRunAt),
    'last_run_at': isoTime(job.lastRunAt),
    ...lastResultView(runtime, job),
    'last_run_silent': job.lastStatus == null
        ? null
        : job.lastStatus == 'silent',
    'last_error': job.lastError,
    'latest_execution': runs.isEmpty
        ? null
        : _execution(runtime, live ?? runs.first),
    // Clients offer to stop this one.
    'live_execution': live == null ? null : _execution(runtime, live),
    'deliver': deliveryName(runtime, job.deliver),
    'origin': null,
    'enabled_toolsets': job.toolsets,
    'workdir': null,
    'profile': profile,
    'profile_name': profile,
    'hermes_home': '',
    'is_default_profile': isRootProfile(runtime, profile),
    'external_scheduler': false,
  };
}

/// What a job waits for and what is known about it. Nothing for one with a time.
JsonMap triggerView(ClawRuntime runtime, CronJob job) {
  if (job.schedule case RunWhen(:final trigger)) {
    final state = runtime.cron.triggers.stateOf(job.id);
    return {
      'trigger': {
        ...trigger.toJson(),
        if (trigger case RoutineEnded(:final jobId))
          'job_name': ?runtime.cron.find(jobId)?.name,
      },
      'trigger_state': {
        'looked_at': isoTime(state.lookedAt),
        'changed_at': isoTime(state.changedAt),
        'problem': state.problem,
        'has_key': state.hasHookKey,
      },
    };
  }
  return const {};
}

/// A run as a row of the execution ledger of Hermes.
JsonMap _execution(ClawRuntime runtime, CronRun run) => {
  'id': run.id,
  'job_id': run.jobId,
  ..._outcomeOf(runtime, run),
  'claimed_at': isoTime(run.startedAt ?? run.scheduledFor),
  'started_at': isoTime(run.startedAt),
  'finished_at': isoTime(run.endedAt),
  'error': run.error,
};

/// The runs of a job, newest first: the session of each, or a note where a run
/// left none.
List<JsonMap> cronRunRows(ClawRuntime runtime, CronJob job, int limit) => [
  for (final run in runtime.cron.runs(job.id, limit: limit))
    _runRow(runtime, job, run),
];

JsonMap _runRow(ClawRuntime runtime, CronJob job, CronRun run) {
  final sessionId = run.sessionId;
  final session = sessionId == null ? null : runtime.sessions.find(sessionId);
  final profile = job.agentId;
  final outcome = _outcomeOf(runtime, run);
  if (session != null) {
    return {
      ...sessionRow(runtime, session),
      'archived': session.isArchived,
      // Desktop shows how long it took.
      'ended_at': run.endedAt?.epochSeconds,
      'scheduler_owned': run.endedAt == null,
      'execution_outcome': outcome,
      // Ours. Nobody opens the chat of a result that a messenger got, and the
      // preview of a chat is what the agent was told.
      'unread': run.isUnread,
      'summary': run.error ?? run.summary,
    };
  }
  final at = (run.startedAt ?? run.scheduledFor).epochSeconds;
  return {
    'id': 'cron_output:${job.id}:${run.id}',
    'title': run.status == 'missed'
        ? runtime.say('Missed run')
        : runtime.say('Run without a chat'),
    'preview': run.error ?? run.summary,
    'source': 'cron_output',
    'started_at': at,
    'last_active': at,
    'ended_at': at,
    'input_tokens': 0,
    'output_tokens': 0,
    'message_count': 0,
    'tool_call_count': 0,
    'model': null,
    'cwd': null,
    'archived': false,
    'is_active': false,
    // Ours, as in the row of a session: a failure nobody has seen.
    'unread': run.isUnread,
    'profile': profile,
    'execution_outcome': outcome,
  };
}

/// How [run] went and, when its result did not arrive, what became of that, in
/// the words of `_classify_delivery_outcome` of Hermes.
JsonMap _outcomeOf(ClawRuntime runtime, CronRun run) => {
  'status': _outcome(run.status),
  'delivery_outcome': ?switch (runtime.cron.unsentOf(run)?.status) {
    DeliveryStatus.failed => 'failed',
    DeliveryStatus.pending || DeliveryStatus.sending => 'queued',
    DeliveryStatus.unknown || DeliveryStatus.sent || null => null,
  },
};

/// The words of the execution ledger of Hermes.
String _outcome(String status) => switch (status) {
  'ok' || 'silent' => 'completed',
  'running' => 'running',
  'missed' => 'missed',
  'interrupted' => 'cancelled',
  _ => 'failed',
};
