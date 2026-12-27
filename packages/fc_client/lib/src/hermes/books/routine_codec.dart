/// Cron jobs of Hermes as routines, and back.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/routines.dart';

/// Where a result goes that stays on the machine, in a chat of its own.
const String localDelivery = 'local';

Routine routineOf(
  HermesCronJob job, {
  required String machineId,
  required String agentId,
}) {
  final raw = job.raw;
  final isPaused = job.state == 'paused';
  return Routine(
    machineId: machineId,
    agentId: job.profile ?? agentId,
    id: job.id,
    name: job.name,
    timing: timingOf(job),
    prompt: job.prompt ?? '',
    model: job.model,
    deliverTo: job.deliver == localDelivery ? null : job.deliver,
    isEnabled: job.isEnabled && !isPaused,
    isDone: job.state == 'completed',
    nextRunAt: isPaused ? null : job.nextRunAt,
    lastRunAt: job.lastRunAt,
    lastResult: job.state == 'running'
        ? RoutineResult.running
        : _resultOf(job.lastStatus),
    lastError: job.lastStatus == 'delivery_failed'
        ? raw.text('last_delivery_error')
        : job.lastError,
    waitingFor: _waitOf(raw.text('waiting_reason'), raw.text('waiting_kind')),
    // Scripts and watchers decide themselves whether the agent runs at all.
    canEdit:
        !raw.flag('no_agent') &&
        raw.text('script') == null &&
        raw.text('monitor_script') == null &&
        raw.text('monitor_url') == null,
  );
}

/// Only the gateway of this app says so: [reason] in the language of its phone,
/// and [kind] as the token of an `EnergyReason`, which phones did not send at
/// first. Hermes itself runs on machines without such limits.
RoutineWait? _waitOf(String? reason, String? kind) => reason == null
    ? null
    : switch (kind ?? reason) {
        'empty_battery' || 'The battery is almost empty' => RoutineWait(
          RoutineWaitKind.emptyBattery,
          text: reason,
        ),
        'overheated' || 'The phone is too hot' => RoutineWait(
          RoutineWaitKind.overheated,
          text: reason,
        ),
        _ => RoutineWait(RoutineWaitKind.other, text: reason),
      };

RoutineTiming timingOf(HermesCronJob job) {
  final schedule = job.raw.object('schedule');
  switch (schedule?.str('kind')) {
    case 'once':
      final at = DateTime.tryParse(schedule!.str('run_at') ?? '');
      if (at != null) return RunOnce(at.toUtc());
    case 'interval':
      if (schedule!.integer('minutes') case final minutes? when minutes > 0) {
        return RunEvery(Duration(minutes: minutes));
      }
    case 'cron':
      if (schedule!.text('expr') case final expression?) {
        return RunByCron(expression, timeZone: job.raw.text('timezone'));
      }
  }
  // The socket lists a job with its schedule in words only.
  return _timingOfText(job.schedule ?? '', job.raw.text('timezone'));
}

final RegExp _interval = RegExp(r'^every (\d+)\s*(m|h|d)$');

/// Five fields. Minute, hour and day are never words, which tells a schedule
/// from a sentence of five words.
final RegExp _cron = RegExp(
  r'^([\d*,/-]+ ){2}[\d*,/?LW-]+( [\dA-Za-z*,/#?L-]+){2}$',
);

RoutineTiming _timingOfText(String text, String? timeZone) {
  if (_interval.firstMatch(text) case final match?) {
    final count = int.parse(match[1]!);
    return RunEvery(switch (match[2]) {
      'h' => Duration(hours: count),
      'd' => Duration(days: count),
      _ => Duration(minutes: count),
    });
  }
  if (_cron.hasMatch(text)) {
    return RunByCron(text, timeZone: timeZone);
  }
  final at = DateTime.tryParse(text);
  return at == null ? RunOtherwise(text) : RunOnce(at.toUtc());
}

/// The schedule as `parse_schedule` of Hermes reads it. Intervals are whole
/// minutes there, at least one.
String scheduleTextOf(RoutineTiming timing) => switch (timing) {
  RunOnce(:final at) => at.toUtc().toIso8601String(),
  RunEvery(:final interval) =>
    'every ${interval.inMinutes < 1 ? 1 : interval.inMinutes}m',
  RunByCron(:final expression) => expression,
  RunOtherwise(:final text) => text,
};

String? timeZoneOf(RoutineTiming timing) =>
    timing is RunByCron ? timing.timeZone : null;

/// The fields of a new job.
JsonMap newJobFields(RoutineDraft draft) => {
  'name': draft.name,
  'prompt': draft.prompt,
  'schedule': scheduleTextOf(draft.timing),
  'timezone': ?timeZoneOf(draft.timing),
  'model': ?draft.model,
  'deliver': draft.deliverTo ?? localDelivery,
  if (!draft.isEnabled) 'paused': true,
};

/// The fields of [draft] that differ from [routine]. Everything else of the job
/// is left as it is, also what this app does not know.
JsonMap changedFields(Routine routine, RoutineDraft draft) {
  final schedule = scheduleTextOf(draft.timing);
  final zone = timeZoneOf(draft.timing);
  final isRescheduled =
      schedule != scheduleTextOf(routine.timing) ||
      zone != timeZoneOf(routine.timing);
  return {
    if (draft.name != routine.name) 'name': draft.name,
    if (draft.prompt != routine.prompt) 'prompt': draft.prompt,
    if (isRescheduled) 'schedule': schedule,
    if (isRescheduled && draft.timing is RunByCron) 'timezone': zone,
    if (draft.model != routine.model) 'model': draft.model,
    // A provider pinned for the old model would not fit the new one.
    if (draft.model != routine.model) 'provider': null,
    if (draft.deliverTo != routine.deliverTo)
      'deliver': draft.deliverTo ?? localDelivery,
  };
}

/// One past run. [row] is the session it ran in, or, for a job without an
/// agent, the record of the output.
RoutineRun runOf(
  HermesSessionRow row, {
  required String machineId,
  required String agentId,
}) {
  final raw = row.raw;
  final endedAt = raw.number('ended_at');
  final started = row.startedAt;
  // A run with a session tells how it went apart from it, because the session
  // of a failed run ends like any other.
  final status =
      raw.object('execution_outcome')?.text('status') ??
      raw.text('status') ??
      raw.text('outcome') ??
      // A run without a session has only a title: "FAILED · no such file".
      (row.id.startsWith('cron_output:')
          ? row.title?.split(' · ').first.toLowerCase()
          : null);
  final isRunning = endedAt == null && raw.flag('is_active');
  final result = isRunning
      ? RoutineResult.running
      : _resultOf(status) ??
            (raw.text('end_reason')?.contains('error') ?? false
                ? RoutineResult.failed
                : RoutineResult.ok);
  final duration = endedAt == null || started == null
      ? null
      : dateTimeFromEpochSeconds(endedAt).difference(started);
  return RoutineRun(
    id: row.id,
    result: result,
    startedAt: started,
    duration: duration == null || duration.isNegative ? null : duration,
    summary: row.preview ?? row.title,
    error: raw.text('error'),
    chat: row.id.startsWith('cron_output:')
        ? null
        : ChatRef(
            machineId: machineId,
            agentId: row.profile ?? agentId,
            chatId: row.id,
          ),
  );
}

RoutineResult? _resultOf(String? status) => switch (status) {
  'ok' || 'success' || 'completed' => RoutineResult.ok,
  'error' || 'failed' || 'failure' || 'timeout' => RoutineResult.failed,
  // It worked, but nobody got the result.
  'delivery_failed' => RoutineResult.failed,
  'skipped' || 'cancelled' || 'missed' => RoutineResult.skipped,
  'running' => RoutineResult.running,
  _ => null,
};
