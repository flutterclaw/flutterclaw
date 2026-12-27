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

/// The outcome of the last run; a silent run succeeded.
String? cronStatus(String? status) => switch (status) {
  null => null,
  'ok' || 'silent' => 'ok',
  _ => 'error',
};

/// A schedule in the words Hermes shows.
String scheduleDisplay(CronSchedule schedule) => switch (schedule) {
  RunOnce(:final at) => 'once at ${_minute(at)}',
  RunEvery(:final interval) => 'every ${interval.inMinutes}m',
  RunOnCron(:final expression) => expression,
};

String _minute(DateTime at) =>
    at.toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ');

JsonMap _schedule(CronSchedule schedule) => {
  ...switch (schedule) {
    RunOnce(:final at) => {'kind': 'once', 'run_at': isoTime(at)},
    RunEvery(:final interval) => {
      'kind': 'interval',
      'minutes': interval.inMinutes,
    },
    RunOnCron(:final expression) => {'kind': 'cron', 'expr': expression},
  },
  'display': scheduleDisplay(schedule),
};

/// Where a job sends its result: `local` keeps it on the phone.
String deliveryName(DeliveryTarget? target) => switch (target) {
  null => 'local',
  DeliveryTarget(:final channel, :final chatId, threadId: null) =>
    '$channel:$chatId',
  DeliveryTarget(:final channel, :final chatId, :final threadId) =>
    '$channel:$chatId:$threadId',
};

/// A job as `/api/cron/jobs` returns it.
JsonMap cronJobView(ClawRuntime runtime, CronJob job) {
  final profile = job.agentId;
  final isPaused = job.state == CronJobState.paused;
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
    'repeat': {'times': job.repeatLimit, 'completed': job.runCount},
    'enabled': job.state == CronJobState.active,
    'state': cronState(job.state),
    'paused_at': null,
    'paused_reason': isPaused ? job.lastError : null,
    // Ours: why a job that is due does not run yet.
    'waiting_reason': runtime.cron.waitingFor(job)?.text,
    // Ours: results nobody has read, and who set the job up or changed it last.
    'unread_count': job.unreadCount,
    'changed_by': job.lastChange?.label,
    'changed_at': isoTime(job.lastChange?.at),
    'created_at': isoTime(job.createdAt),
    'next_run_at': isoTime(job.nextRunAt),
    'last_run_at': isoTime(job.lastRunAt),
    'last_status': cronStatus(job.lastStatus),
    'last_run_silent': job.lastStatus == null
        ? null
        : job.lastStatus == 'silent',
    'last_error': job.lastError,
    'last_delivery_error': null,
    'deliver': deliveryName(job.deliver),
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
  final outcome = {'status': _outcome(run.status)};
  if (session != null) {
    return {
      ...sessionRow(runtime, session),
      'archived': session.isArchived,
      'scheduler_owned': run.endedAt == null,
      'execution_outcome': outcome,
    };
  }
  final at = (run.startedAt ?? run.scheduledFor).epochSeconds;
  return {
    'id': 'cron_output:${job.id}:${run.id}',
    'title': run.status == 'missed' ? 'Missed run' : 'Run without a session',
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
    'profile': profile,
    'execution_outcome': outcome,
  };
}

/// The words of the execution ledger of Hermes.
String _outcome(String status) => switch (status) {
  'ok' || 'silent' => 'completed',
  'running' => 'running',
  _ => 'failed',
};
