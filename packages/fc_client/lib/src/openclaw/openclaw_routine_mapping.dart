import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/chat.dart';
import '../api/routines.dart';
import '../routines/by_hand.dart';

/// A job of the gateway as the app shows it.
Routine routineOf(CronJob job, String machineId, String defaultAgent) {
  final payload = job.payload;
  final timing = switch (job) {
    // A phone with this app says so of a routine that waits for something.
    CronJob(
      schedule: CronExpression(expression: byHandExpression),
      isEnabled: true,
      :final description?,
    ) =>
      RunOtherwise(description),
    _ => timingOf(job.schedule),
  };
  final isByHand = timing is RunByHand;
  return Routine(
    machineId: machineId,
    agentId: job.agentId ?? defaultAgent,
    id: job.id,
    name: job.name,
    timing: timing,
    prompt: switch (payload) {
      CronAgentTurn(:final message) => message,
      CronSystemEvent(:final text) => text,
      CronOtherPayload(:final kind) => kind,
    },
    model: payload is CronAgentTurn ? payload.model : null,
    deliverTo: targetOf(job.delivery),
    isEnabled: isByHand || job.isEnabled,
    isDone: job.schedule is CronAt && job.lastRunAt != null && !job.isEnabled,
    countsFrom: job.createdAt,
    nextRunAt: isByHand ? null : job.nextRunAt,
    lastRunAt: job.lastRunAt,
    lastResult: job.isRunning
        ? RoutineResult.running
        : switch (job.lastStatus) {
            'ok' => RoutineResult.ok,
            'error' => RoutineResult.failed,
            'skipped' => RoutineResult.skipped,
            _ => null,
          },
    lastError: job.lastError,
    waitingFor: switch (job.deferredReason) {
      null => null,
      'busy' => const RoutineWait(RoutineWaitKind.busy, text: 'busy'),
      'active-hours' => const RoutineWait(
        RoutineWaitKind.offHours,
        text: 'active-hours',
      ),
      final reason => RoutineWait(RoutineWaitKind.other, text: reason),
    },
    canEdit: job.schedule is! CronOther && payload is! CronOtherPayload,
  );
}

RoutineTiming timingOf(CronSchedule schedule) => switch (schedule) {
  CronAt(:final time) => RunOnce(time),
  CronEvery(:final interval) => RunEvery(interval),
  CronExpression(expression: byHandExpression) => const RunByHand(),
  CronExpression(:final expression, :final timeZone) => RunByCron(
    expression,
    timeZone: timeZone,
  ),
  CronOther(:final kind) => RunOtherwise(kind),
};

CronSchedule scheduleOf(RoutineTiming timing) => switch (timing) {
  RunOnce(:final at) => CronAt(at),
  RunEvery(:final interval) => CronEvery(interval),
  RunByCron(:final expression, :final timeZone) => CronExpression(
    expression,
    timeZone: timeZone,
  ),
  RunByHand() => const CronExpression(byHandExpression),
  RunOtherwise(:final text) => CronOther(text, const {}),
  // Nothing OpenClaw has. The editor does not offer it there.
  RunOnEvent() => const CronOther('event', {}),
};

/// Whether the gateway is told to run it by itself.
bool _startsItself(RoutineTiming timing, {required bool isEnabled}) =>
    isEnabled && timing is! RunByHand;

bool startsItself(RoutineDraft draft) =>
    _startsItself(draft.timing, isEnabled: draft.isEnabled);

/// Whether two timings say the same.
bool isSameTiming(RoutineTiming a, RoutineTiming b) => switch ((a, b)) {
  (final RunOnce a, final RunOnce b) => a.at.isAtSameMomentAs(b.at),
  (final RunEvery a, final RunEvery b) => a.interval == b.interval,
  (final RunByCron a, final RunByCron b) =>
    a.expression == b.expression && a.timeZone == b.timeZone,
  (RunByHand(), RunByHand()) => true,
  (final RunOnEvent a, final RunOnEvent b) => a.trigger == b.trigger,
  (final RunOtherwise a, final RunOtherwise b) => a.text == b.text,
  _ => false,
};

/// Where a job sends its result, as one text: `<channel>:<recipient>`, a
/// channel, or the address of a webhook.
String? targetOf(CronDelivery? delivery) => switch (delivery) {
  null || CronDelivery(mode: 'none') => null,
  CronDelivery(mode: 'webhook', :final to) => to,
  CronDelivery(:final channel, :final to) =>
    channel == null
        ? 'announce'
        : to == null
        ? channel
        : '$channel:$to',
};

/// The delivery that [target] names; see [targetOf].
CronDelivery deliveryOf(String? target) {
  if (target == null || target.isEmpty) return const CronDelivery();
  if (target.startsWith('http://') || target.startsWith('https://')) {
    return CronDelivery(mode: 'webhook', to: target);
  }
  if (target == 'announce') return const CronDelivery(mode: 'announce');
  final colon = target.indexOf(':');
  return colon < 0
      ? CronDelivery(mode: 'announce', channel: target)
      : CronDelivery(
          mode: 'announce',
          channel: target.substring(0, colon),
          to: target.substring(colon + 1),
        );
}

/// What differs between [routine] and [draft], and nothing else, so that the
/// gateway keeps all other fields of the job.
JsonMap patchOf(Routine routine, RoutineDraft draft, {required bool isNote}) {
  final patch = <String, Object?>{};
  if (draft.name != routine.name) patch['name'] = draft.name;
  if (draft.agentId != routine.agentId) patch['agentId'] = draft.agentId;
  final enabled = startsItself(draft);
  if (enabled != _startsItself(routine.timing, isEnabled: routine.isEnabled)) {
    patch['enabled'] = enabled;
  }
  if (!isSameTiming(draft.timing, routine.timing)) {
    patch['schedule'] = scheduleOf(draft.timing).toJson();
  }
  final prompt = draft.prompt != routine.prompt;
  final model = draft.model != routine.model && !isNote;
  if (prompt || model) {
    patch['payload'] = <String, Object?>{
      'kind': isNote ? 'systemEvent' : 'agentTurn',
      if (prompt) isNote ? 'text' : 'message': draft.prompt,
      // Null takes the model of the job away.
      if (model) 'model': draft.model,
    };
  }
  if (draft.deliverTo != routine.deliverTo) {
    patch['delivery'] = deliveryOf(draft.deliverTo).toJson();
  }
  return patch;
}

RoutineRun runOf(CronRun run, Routine routine) {
  final key = run.sessionKey;
  return RoutineRun(
    id: run.runId ?? '${run.jobId}:${run.at?.millisecondsSinceEpoch}',
    result: run.succeeded
        ? RoutineResult.ok
        : run.status == 'skipped'
        ? RoutineResult.skipped
        : run.status == 'ok'
        ? RoutineResult.notSent
        : RoutineResult.failed,
    startedAt: run.at,
    duration: run.duration,
    summary: run.summary,
    error: run.error,
    chat: key == null
        ? null
        : ChatRef(
            machineId: routine.machineId,
            agentId: routine.agentId,
            chatId: key,
          ),
  );
}
