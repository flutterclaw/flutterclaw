/// Cron jobs of Hermes as routines, and back.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/routines.dart';
import '../../routines/by_hand.dart';
import 'trigger_codec.dart';

/// Results nobody has read, by the id of their job.
typedef UnreadResults = Map<String, int>;

/// Where a result goes that stays on the machine, in a chat of its own.
const String localDelivery = 'local';

Routine routineOf(
  HermesCronJob job, {
  required String machineId,
  required String agentId,
  UnreadResults unread = const {},
}) {
  final raw = job.raw;
  final timing = timingOf(job);
  final isByHand = timing is RunByHand;
  final isPaused = job.state == 'paused';
  final repeat = raw.object('repeat');
  return Routine(
    machineId: machineId,
    agentId: job.profile ?? agentId,
    id: job.id,
    name: job.name,
    timing: timing,
    prompt: job.prompt ?? '',
    model: job.model,
    deliverTo: job.deliver == localDelivery ? null : job.deliver,
    isEnabled: isByHand || job.isEnabled && !isPaused,
    isDone: job.state == 'completed',
    // The gateway of this app keeps the beat, Hermes itself starts a new one.
    countsFrom: raw.containsKey('unread_count')
        ? DateTime.tryParse(raw.text('created_at') ?? '')?.toUtc()
        : null,
    // For what waits for something, it is only the time of the next look.
    nextRunAt: isPaused || isByHand || timing is RunOnEvent
        ? null
        : job.nextRunAt,
    lastRunAt: job.lastRunAt,
    lastResult: _isRunning(job)
        ? RoutineResult.running
        : _resultOf(job.lastStatus),
    lastError: job.lastStatus == 'delivery_failed'
        ? raw.text('last_delivery_error')
        : job.lastError,
    isResultWaiting: raw.object('last_delivery_queued')?.isNotEmpty ?? false,
    waitingFor: _waitOf(raw.text('waiting_reason'), raw.text('waiting_kind')),
    // Scripts and watchers decide themselves whether the agent runs at all.
    canEdit:
        !raw.flag('no_agent') &&
        raw.text('script') == null &&
        raw.text('monitor_script') == null &&
        raw.text('monitor_url') == null,
    // The server limits a job for one instant to one run by itself.
    repeatLimit: timing is RunOnce ? null : repeat?.integer('times'),
    runCount: repeat?.integer('completed') ?? 0,
    unreadCount: raw.integer('unread_count') ?? unread[job.id] ?? 0,
    triggerNews: triggerNewsOf(raw.object('trigger_state')),
    lastChange: switch (raw.text('changed_by')) {
      null => null,
      final by => RoutineChange(
        by: by,
        at: DateTime.tryParse(raw.text('changed_at') ?? '')?.toUtc(),
      ),
    },
  );
}

/// Whether the server would start [job] by itself although it stands for one that
/// only runs by hand. Starting such a job turns it on.
bool mustPause(HermesCronJob job) =>
    job.raw.object('schedule')?.str('kind') != 'manual' &&
    timingOf(job) is RunByHand &&
    job.isEnabled &&
    job.state != 'paused';

/// Hermes keeps this apart from the state of the job, in the newest entry of its
/// log that has not ended.
bool _isRunning(HermesCronJob job) {
  bool isOpen(JsonMap? execution) =>
      const {'claimed', 'running'}.contains(execution?.text('status'));
  return job.state == 'running' ||
      isOpen(job.raw.object('live_execution')) ||
      isOpen(job.raw.object('latest_execution'));
}

/// Only the gateway of this app says so: [reason] in the language of its phone,
/// and [kind] as the token of a `CronHold`, which phones did not send at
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
        'offline' => RoutineWait(RoutineWaitKind.offline, text: reason),
        _ => RoutineWait(RoutineWaitKind.other, text: reason),
      };

RoutineTiming timingOf(HermesCronJob job) {
  if (job.raw.object('trigger') case final trigger?) {
    final known = triggerOf(trigger);
    return known == null ? RunOtherwise(job.schedule ?? '') : RunOnEvent(known);
  }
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
        return _byCron(expression, job.raw.text('timezone'));
      }
    case 'manual':
      return const RunByHand();
  }
  // The socket lists a job with its schedule in words only.
  return _timingOfText(job.schedule ?? '', job.raw.text('timezone'));
}

RoutineTiming _byCron(String expression, String? timeZone) =>
    expression == byHandExpression
    ? const RunByHand()
    : RunByCron(expression, timeZone: timeZone);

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
  if (text == 'manual') return const RunByHand();
  if (_cron.hasMatch(text)) return _byCron(text, timeZone);
  final at = DateTime.tryParse(text);
  return at == null ? RunOtherwise(text) : RunOnce(at.toUtc());
}

/// The schedule as `parse_schedule` of Hermes reads it. Intervals are whole
/// minutes there, at least one. An event is not in it, see [_whenFields].
String scheduleTextOf(RoutineTiming timing) => switch (timing) {
  RunOnce(:final at) => at.toUtc().toIso8601String(),
  RunEvery(:final interval) =>
    'every ${interval.inMinutes < 1 ? 1 : interval.inMinutes}m',
  RunByCron(:final expression) => expression,
  RunByHand() => byHandExpression,
  RunOtherwise(:final text) => text,
  RunOnEvent() => '',
};

/// What tells a server when a job runs.
JsonMap _whenFields(RoutineTiming timing) => timing is RunOnEvent
    ? {'trigger': triggerFields(timing.trigger)}
    : {'schedule': scheduleTextOf(timing)};

bool _isSameTiming(RoutineTiming a, RoutineTiming b) => switch ((a, b)) {
  (final RunOnEvent a, final RunOnEvent b) => a.trigger == b.trigger,
  _ => scheduleTextOf(a) == scheduleTextOf(b) && timeZoneOf(a) == timeZoneOf(b),
};

String? timeZoneOf(RoutineTiming timing) =>
    timing is RunByCron ? timing.timeZone : null;

/// The fields of a new job.
JsonMap newJobFields(RoutineDraft draft) => {
  'name': draft.name,
  'prompt': draft.prompt,
  ..._whenFields(draft.timing),
  'timezone': ?timeZoneOf(draft.timing),
  'model': ?draft.model,
  'deliver': draft.deliverTo ?? localDelivery,
  'repeat': ?repeatOf(draft),
  if (!draft.isEnabled || draft.timing is RunByHand) 'paused': true,
};

/// The limit that [draft] asks for, where one makes sense.
int? repeatOf(RoutineDraft draft) => switch (draft.timing) {
  RunEvery() || RunByCron() || RunOnEvent() => draft.repeatLimit,
  RunOnce() || RunByHand() || RunOtherwise() => null,
};

/// The fields of [draft] that differ from [routine]. Everything else of the job
/// is left as it is, also what this app does not know.
JsonMap changedFields(Routine routine, RoutineDraft draft) {
  final zone = timeZoneOf(draft.timing);
  final isRescheduled = !_isSameTiming(draft.timing, routine.timing);
  return {
    if (draft.name != routine.name) 'name': draft.name,
    if (draft.prompt != routine.prompt) 'prompt': draft.prompt,
    if (isRescheduled) ..._whenFields(draft.timing),
    if (isRescheduled && draft.timing is RunByCron) 'timezone': zone,
    if (draft.model != routine.model) 'model': draft.model,
    // A provider pinned for the old model would not fit the new one.
    if (draft.model != routine.model) 'provider': null,
    if (draft.deliverTo != routine.deliverTo)
      'deliver': draft.deliverTo ?? localDelivery,
    // Left out, the limit would stay.
    if (repeatOf(draft) != routine.repeatLimit)
      'repeat': repeatOf(draft) ?? 'forever',
  };
}

/// One past run. [row] is the session it ran in, or, for a run that left none,
/// the record of its output.
///
/// The preview of a session is what the agent was told. What came of it says
/// [delivered], the entry of the inbox.
RoutineRun runOf(
  HermesSessionRow row, {
  required String machineId,
  required String agentId,
  HermesInboxItem? delivered,
}) {
  final raw = row.raw;
  final endedAt = raw.number('ended_at');
  final started = row.startedAt;
  final hasSession = !row.id.startsWith('cron_output:');
  // Without a session there is only a title: "FAILED · no such file".
  final [label, ...reason] = (row.title ?? '').split(' · ');
  // A run with a session tells how it went apart from it, because the session
  // of a failed run ends like any other.
  final outcome = raw.object('execution_outcome');
  final status =
      outcome?.text('status') ??
      raw.text('status') ??
      raw.text('outcome') ??
      (hasSession ? null : label.toLowerCase());
  final isRunning = endedAt == null && raw.flag('is_active');
  final ended =
      _resultOf(status) ??
      ((delivered?.isFailed ?? false) ||
              (raw.text('end_reason')?.contains('error') ?? false)
          ? RoutineResult.failed
          : RoutineResult.ok);
  final result = isRunning
      ? RoutineResult.running
      : ended == RoutineResult.ok &&
            outcome?.text('delivery_outcome') == 'failed'
      ? RoutineResult.notSent
      : ended;
  final duration = endedAt == null || started == null
      ? null
      : dateTimeFromEpochSeconds(endedAt).difference(started);
  final preview = hasSession
      ? delivered?.preview ?? raw.text('summary')
      : row.preview;
  final isOk = result == RoutineResult.ok || result == RoutineResult.notSent;
  return RoutineRun(
    id: row.id,
    result: result,
    startedAt: started,
    duration: duration == null || duration.isNegative ? null : duration,
    summary: hasSession || isOk ? preview : null,
    error:
        raw.text('error') ??
        (hasSession || isOk
            ? null
            : preview ?? (reason.isEmpty ? null : reason.join(' · '))),
    chat: hasSession
        ? ChatRef(
            machineId: machineId,
            agentId: row.profile ?? agentId,
            chatId: row.id,
          )
        : null,
    isUnread: delivered?.isUnread ?? raw.flag('unread'),
  );
}

RoutineResult? _resultOf(String? status) => switch (status) {
  'ok' || 'success' || 'completed' => RoutineResult.ok,
  'error' || 'failed' || 'failure' || 'timeout' => RoutineResult.failed,
  'delivery_failed' => RoutineResult.notSent,
  'skipped' || 'missed' => RoutineResult.skipped,
  // Nobody knows how an unknown one went, only that it did not end.
  'cancelled' || 'unknown' => RoutineResult.stopped,
  'running' => RoutineResult.running,
  _ => null,
};
