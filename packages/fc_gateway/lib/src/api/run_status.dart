import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'answer_files.dart';
import 'api_call.dart';
import 'path_scrubber.dart';
import 'run_book.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// `hermes.run`: where [run] is, read from what the runtime has stored, so that
/// it is the same before and after a restart.
JsonMap runStatus(
  ClawRuntime runtime,
  Run run, {
  required bool canApprove,
  required DateTime now,
}) {
  final scrub = PathScrubber(runtime);
  final admission = runtime.prompts.find(run.admissionId)!;
  final session = runtime.sessions.find(admission.sessionId);
  final agent = runtime.agents.find(admission.agentId);
  final generation = admission.generation;
  final pending = generation == null || !canApprove
      ? const <JsonMap>[]
      : _pending(runtime, admission, generation, scrub, now);
  final result = admission.status == AdmissionStatus.terminal
      ? TurnResult.stored(runtime, admission)
      : null;
  final status = switch (admission.status) {
    AdmissionStatus.queued => 'queued',
    AdmissionStatus.started when run.isStopRequested => 'stopping',
    AdmissionStatus.started when pending.isNotEmpty => 'waiting_for_approval',
    AdmissionStatus.started => 'running',
    AdmissionStatus.unknown => 'unknown',
    AdmissionStatus.terminal => switch (result!.outcome) {
      TurnOutcome.completed => 'completed',
      TurnOutcome.failed => 'failed',
      TurnOutcome.cancelled => 'cancelled',
      // Stopped by a client is cancelled; cut short by the phone is not.
      TurnOutcome.interrupted =>
        run.isStopRequested || result.failure != 'interrupted'
            ? 'cancelled'
            : 'interrupted',
    },
  };
  final model =
      session?.model ?? (agent == null ? null : runtime.models.modelOf(agent));
  return {
    'object': 'hermes.run',
    'run_id': run.runId,
    'status': status,
    'created_at': unixSeconds(run.createdAt),
    'updated_at': unixSeconds(run.updatedAt),
    'session_id': admission.sessionId,
    'model': agent?.name ?? '',
    'last_event': run.lastEvent,
    'output': result == null
        ? ''
        : replyText(result, scrub, files: fileLines(runtime, result.media)),
    'usage': result == null
        ? const <String, Object?>{}
        : usageBlock(result.usage),
    'runtime': runtimeBlock(result?.model ?? model),
    if (result != null) ...outcomeFlags(result),
    if (status == 'failed') 'error': turnErrorText(result!),
    'admission_id': admission.id,
    'execution_generation': generation,
    'pending_controls': pending,
  };
}

List<JsonMap> _pending(
  ClawRuntime runtime,
  Admission admission,
  int generation,
  PathScrubber scrub,
  DateTime now,
) => [
  for (final prompt in runtime.interactions.open(
    sessionId: admission.sessionId,
  ))
    if (prompt.generation == generation)
      {
        ...switch (prompt) {
          ApprovalPrompt() => pendingApproval(prompt, scrub: scrub),
          ClarifyPrompt() => pendingClarify(prompt, scrub: scrub),
        },
        if (prompt.deadline case final deadline?)
          'remaining_s': deadline.difference(now).inMilliseconds / 1000,
      },
];
