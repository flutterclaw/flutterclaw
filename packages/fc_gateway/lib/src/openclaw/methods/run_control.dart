import 'package:fc_runtime/fc_runtime.dart';

import '../wire/hub.dart';

/// Stops the run [runId] of [session], whether it goes on or waits. Without
/// one it stops everything clients of this protocol have there, and whatever
/// is running. With [withOthers] what came in elsewhere, such as from a chat
/// app, does not wait any longer either. Returns the ids of the runs it stopped.
Future<List<String>> stopRuns(
  OpenClawHub hub,
  SessionRecord session, {
  String? runId,
  bool withOthers = false,
}) async {
  final runtime = hub.context.runtime;
  final stopped = <String>[];
  final pending = runtime.sessions
      .snapshot(session.id, messageLimit: 0)
      .pending;
  Admission? running;
  for (final admission in pending) {
    if (runId != null && admission.submissionId != runId) continue;
    if (admission.status == AdmissionStatus.started) {
      running = admission;
    } else if (admission.status == AdmissionStatus.queued) {
      // Messages from chat apps stay, unless one is meant.
      if (runId == null &&
          !withOthers &&
          hub.relay.runs.find(admission.submissionId)?.id != admission.id) {
        continue;
      }
      try {
        await runtime.prompts.cancel(admission.id);
        stopped.add(admission.submissionId);
      } on RuntimeRefusal {
        // It started in the meantime.
        running = admission;
      }
    }
  }
  if (running == null) return stopped;
  await runtime.prompts.interrupt(
    session.id,
    generation: runtime.prompts.find(running.id)?.generation,
    // Nothing in this protocol starts a queue that was held.
    holdQueue: false,
  );
  return [running.submissionId, ...stopped];
}
