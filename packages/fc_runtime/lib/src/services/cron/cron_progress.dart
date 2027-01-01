import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/session.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import 'cron_trouble.dart';

/// Whether the run of [job] in [sessionId] has done something, or may have, that
/// must not be done a second time: sent a message, changed a file, or given work
/// to a helper. Reading can be done again.
bool hasDoneSomething(Kernel kernel, CronJob job, String sessionId) {
  final agent = kernel.agents.find(job.agentId);
  for (final call in kernel.store.transcript.begunCalls(sessionId)) {
    final match = agent == null
        ? null
        : kernel.toolBox.match(call, agent: agent, by: Principal.system).match;
    // Nobody knows any more what a tool did that is gone.
    if (match == null) return true;
    if (match.tool.riskOf(match.arguments).index >= ToolRisk.write.index) {
      return true;
    }
  }
  return false;
}

/// The chat in which [run] of [job] goes on, because an earlier try has done a
/// part of the task there. Null when it begins anew.
SessionRecord? chatToGoOnIn(Kernel kernel, CronJob job, CronRun run) {
  final trouble = CronTrouble.of(kernel, job.id);
  final sessionId = trouble?.sessionId;
  if (sessionId == null || !trouble!.isTriedAgainBy(run, job.schedule)) {
    return null;
  }
  return kernel.sessions.find(sessionId);
}

/// Notes that the job [jobId] has another task or other tools than its run that
/// goes on now, if there is one. What that run has begun is not to be finished.
void noteOtherTask(Kernel kernel, String jobId) {
  for (final run in kernel.store.cron.unfinishedRuns) {
    if (run.jobId == jobId) {
      kernel.store.meta.write(otherTaskKeyOf(jobId), run.id);
    }
  }
}

/// Whether the job of [run] got another task while it went on.
bool hasOtherTaskSince(Kernel kernel, CronRun run) =>
    kernel.store.meta.read(otherTaskKeyOf(run.jobId)) == run.id;

String otherTaskKeyOf(String jobId) => 'cron.changed.$jobId';
