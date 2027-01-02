import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../rest/views/cron_input.dart';
import '../rest/views/cron_view.dart';
import '../rest/views/wire_time.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import 'misc_common.dart';

/// `cron.manage`: the routines of one agent, as the cron tool of Hermes
/// describes them.
void addCronMethods(MethodTable table) {
  table.add(
    'cron.manage',
    family: MethodFamily.shared,
    optional: {
      'action': Param.text,
      'name': Param.text,
      'include_disabled': Param.any,
      'schedule': Param.text,
      'prompt': Param.text,
      'repeat': Param.any,
      'continuity': Param.any,
      'deliver': Param.text,
    },
    handler: _manage,
  );
}

/// Actions that change a routine. It works when nobody watches, so only
/// callers that may administer do.
const Set<String> _writes = {'add', 'remove', 'pause', 'resume'};

Future<JsonMap> _manage(HermesCall call) async {
  final action = call.optText('action') ?? 'list';
  if (_writes.contains(action)) call.requireAdmin();
  try {
    return switch (action) {
      'list' => _list(call),
      'add' => await _add(call),
      'remove' => await _remove(call),
      'pause' => await _setState(call, CronJobState.paused),
      'resume' => await _setState(call, CronJobState.active),
      _ => throw RpcError(4016, 'unknown cron action: $action'),
    };
  } on RuntimeRefusal catch (refused) {
    // The tool reports what it could not do in its answer.
    return _failed(refused.detail ?? refused.reason.token);
  }
}

JsonMap _failed(String error) => {'success': false, 'error': error};

/// The job that `name` means among those of the agent.
CronJob? _find(HermesCall call) {
  final job = cronJobNamed(call.runtime, call.optText('name') ?? '');
  return job == null || (call.namesAgent && job.agentId != call.agent.id)
      ? null
      : job;
}

JsonMap _missing(HermesCall call) =>
    _failed("Job '${call.optText('name') ?? ''}' not found.");

JsonMap _list(HermesCall call) {
  final withPaused = wordFlag(call.params['include_disabled']) ?? false;
  final jobs = [
    for (final job in call.runtime.cron.jobs(agentId: call.agent.id))
      if (withPaused || job.state == CronJobState.active)
        _row(call.runtime, job),
  ];
  return {
    'success': true,
    'count': jobs.length,
    'jobs': jobs,
    if (jobs.isNotEmpty) 'gateway_running': true,
    if (call.namesAgent) 'scoped': call.params['profile'] ?? call.agent.id,
  };
}

Future<JsonMap> _add(HermesCall call) async {
  if (wordFlag(call.params['continuity']) ?? false) {
    return _failed(
      call.runtime.say('The phone cannot run routines with “continuity”.'),
    );
  }
  final times = call.params['repeat'];
  final input = CronInput(call.runtime, {
    for (final key in const ['name', 'schedule', 'prompt', 'deliver'])
      key: call.optText(key),
    'repeat': times is String ? int.tryParse(times.trim()) : times,
  }, now: call.context.clock.now());
  final job = await call.runtime.cron.create(
    input.draft(call.agent.id),
    by: call.principal,
  );
  final row = _row(call.runtime, job);
  return {
    'success': true,
    for (final key in const [
      'job_id',
      'name',
      'skill',
      'skills',
      'schedule',
      'repeat',
      'deliver',
      'next_run_at',
    ])
      key: row[key],
    'job': row,
    'message': "Cron job '${job.name}' created.",
    'gateway_running': true,
  };
}

Future<JsonMap> _remove(HermesCall call) async {
  final job = _find(call);
  if (job == null) return _missing(call);
  await call.runtime.cron.delete(job.id);
  return {
    'success': true,
    'message': "Cron job '${job.name}' removed.",
    'removed_job': {
      'id': job.id,
      'name': job.name,
      'schedule': scheduleDisplay(job.schedule),
    },
  };
}

Future<JsonMap> _setState(HermesCall call, CronJobState state) async {
  final job = _find(call);
  if (job == null) return _missing(call);
  if (job.state == CronJobState.completed && state == CronJobState.paused) {
    return _failed(
      call.runtime.say('This routine has finished, so it cannot be paused.'),
    );
  }
  final saved = job.state == state
      ? job
      : await call.runtime.cron.save(
          job.copyWith(state: state),
          by: call.principal,
        );
  return {'success': true, 'job': _row(call.runtime, saved)};
}

String _times(CronJob job) => switch (job.repeatLimit) {
  null => 'forever',
  1 => job.runCount == 0 ? 'once' : '1/1',
  final times => job.runCount == 0 ? '$times times' : '${job.runCount}/$times',
};

JsonMap _row(ClawRuntime runtime, CronJob job) {
  final prompt = job.prompt;
  return {
    'job_id': job.id,
    'name': job.name,
    'skill': job.skills.firstOrNull,
    'skills': job.skills,
    'prompt_preview': prompt.length > 100
        ? '${prompt.substring(0, 100)}...'
        : prompt,
    'model': job.model?.model,
    'provider': job.model?.provider,
    'pinned': job.model != null,
    'base_url': null,
    'schedule': scheduleDisplay(job.schedule),
    'timezone': cronZone(job.schedule),
    ...triggerView(runtime, job),
    'repeat': _times(job),
    'deliver': deliveryName(runtime, job.deliver),
    'next_run_at': isoTime(job.nextRunAt),
    'last_run_at': isoTime(job.lastRunAt),
    'last_status': cronStatus(job.lastStatus),
    'last_delivery_error': null,
    'last_delivery_unverified': null,
    'last_fire_error': null,
    'last_error': job.lastError,
    'enabled': job.state == CronJobState.active,
    'state': cronState(job.state),
    'paused_at': null,
    'paused_reason': job.state == CronJobState.paused ? job.lastError : null,
    'enabled_toolsets': ?job.toolsets,
  };
}
