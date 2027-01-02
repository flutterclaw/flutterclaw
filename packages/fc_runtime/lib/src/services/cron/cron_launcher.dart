import 'package:logging/logging.dart';

import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/refusal.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/old_tool_names.dart';
import '../../tools/policy/session_state.dart' show hasReadStrangers;
import 'cron_notices.dart';
import 'cron_progress.dart';
import 'cron_prompt.dart';
import 'cron_result.dart';
import 'cron_run_watch.dart';
import 'earlier_runs.dart';
import 'heartbeat_routine.dart';

final Logger _log = Logger('fc.cron');

/// Creates the session of a run and submits the prompt of its job.
final class CronLauncher {
  const CronLauncher(this._kernel);

  final Kernel _kernel;

  /// Completes when the run is over, or with null when the runtime is closing:
  /// the run is then taken up by the next process. [onWatch] is called before
  /// the prompt is submitted; returning false gives the run up. [onAdmitted] is
  /// called once the prompt can be stopped.
  Future<CronResult?> launch(
    CronJob job,
    CronRun run, {
    required bool Function(CronRunWatch watch) onWatch,
    required Future<void> Function() onAdmitted,
    String? extraPrompt,
  }) async {
    CronRunWatch? watch;
    try {
      final begun = chatToGoOnIn(_kernel, job, run);
      final text = begun == null
          ? _textFor(job, extraPrompt)
          : _kernel.say('Go on with the task.');
      if (text == null) return const CronResult(CronResult.silent);
      final session = begun == null
          ? await _createSession(job, run)
          : await _withModelOf(job, begun);
      watch = CronRunWatch(_kernel, sessionId: session.id, runId: run.id);
      if (!onWatch(watch)) {
        watch.close();
        return null;
      }
      _kernel.store.cron.setRunSession(run.id, session.id);
      await _submit(job, run, session, text, goesOn: begun != null);
      watch.admitted();
      await onAdmitted();
      return await watch.result;
    } on RuntimeRefusal catch (refusal) {
      watch?.close();
      if (refusal.reason == RefusalReason.runtimeDraining) return null;
      return CronResult(
        CronResult.failed,
        error: _kernel.say('The run could not be started. Details: {details}', {
          'details': refusal.detail ?? refusal.reason.token,
        }),
        canRetry: refusal.reason != RefusalReason.notFound,
      );
    } on Exception catch (error, stack) {
      watch?.close();
      _log.severe('A run could not be started', error.runtimeType, stack);
      return CronResult(
        CronResult.failed,
        error: _kernel.say('The run could not be started.'),
        canRetry: true,
      );
    }
  }

  Future<SessionRecord> _createSession(CronJob job, CronRun run) =>
      _kernel.sessions.create(
        NewSession(
          requestId: 'cron-${run.id}',
          agentId: requireAgent(_kernel, job.agentId).id,
          source: SessionSource.cron,
          title: job.name,
          model: job.model,
          effort: job.effort,
          maxTurns: _kernel.setting('agent.unattended_max_turns', 120),
          toolsets: job.toolsets,
          skills: job.skills,
        ),
        by: Principal.system,
      );

  /// [session], in which [job] goes on. Whoever gives a job another model after a
  /// failure wants that one to do the rest.
  Future<SessionRecord> _withModelOf(CronJob job, SessionRecord session) async {
    if (job.model == session.model && job.effort == session.effort) {
      return session;
    }
    await _kernel.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'cron-model-${session.id}-${session.revision}',
        expectedGeneration: session.generation,
        change: ChangeModel(job.model, effort: job.effort),
      ),
      by: Principal.system,
    );
    return _kernel.sessions.find(session.id) ?? session;
  }

  /// What the agent is asked to do, or null when there is nothing. The tasks of
  /// the heartbeat stand in it, so that they are those of the user with all
  /// addresses in them, and no model is asked for an empty document.
  String? _textFor(CronJob job, String? extraPrompt) {
    final extra = extraPrompt?.trim() ?? '';
    final isHeartbeat = HeartbeatRoutine.isOne(job.prompt);
    final tasks = isHeartbeat
        ? HeartbeatRoutine.tasksIn(requireAgent(_kernel, job.agentId).workspace)
        : null;
    if (isHeartbeat && tasks == null && extra.isEmpty) return null;
    return [job.prompt, ?tasks, if (extra.isNotEmpty) extra].join('\n\n');
  }

  Future<void> _submit(
    CronJob job,
    CronRun run,
    SessionRecord session,
    String text, {
    required bool goesOn,
  }) async {
    final usable = {
      for (final skill in _kernel.skills.installed(job.agentId))
        if (skill.isEnabled) skill.name,
    };
    final events = _kernel.store.cronEvents.ofRun(run.id);
    final timeZone = switch (job.schedule) {
      RunOnCron(:final timeZone?) => timeZone,
      _ => _kernel.host.status.timeZone,
    };
    await _kernel.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: run.id,
        text: text,
        context: goesOn
            ? cronContinuation(
                jobName: job.name,
                now: _kernel.now,
                failure: job.lastError,
                hasReadOthers: hasReadStrangers(_kernel, session.id),
                events: events,
                isDelivered: job.deliver != null,
                timeZone: timeZone,
              )
            : cronContext(
                jobName: job.name,
                now: _kernel.now,
                // What happened tells when it did.
                scheduledFor: events.isEmpty ? run.scheduledFor : _kernel.now,
                lastRun: switch (job.lastRunAt) {
                  final at? => (at: at, status: job.lastStatus),
                  null => null,
                },
                oldNames: oldNamesIn(
                  text,
                  () => [
                    for (final tool in _kernel.tools.toolsOf(job.agentId))
                      tool.descriptor.name,
                  ],
                ),
                earlier: EarlierRuns.of(_kernel, job),
                events: events,
                waitsForEvents: job.schedule is RunWhen,
                isDelivered: job.deliver != null,
                isManual: run.isManual,
                missingSkills: [
                  for (final name in job.skills)
                    if (!usable.contains(name)) name,
                ],
                timeZone: timeZone,
              ),
        deliver: job.deliver,
        isDeliveryApproved: goesWhereOwnerChose(_kernel, job),
      ),
      by: Principal.system,
    );
  }
}
