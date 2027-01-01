import 'dart:async';

import 'package:logging/logging.dart';

import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import 'cron_launcher.dart';
import 'cron_record.dart';
import 'cron_result.dart';
import 'cron_run_in_progress.dart';
import 'cron_run_watch.dart';

final Logger _log = Logger('fc.cron');

/// The runs in progress, from their start until their end is recorded. When a
/// job runs is up to `LocalCron`.
final class CronRuns {
  CronRuns(this._kernel, {required this._onRecorded})
    : _launcher = CronLauncher(_kernel);

  final Kernel _kernel;
  final CronLauncher _launcher;

  /// The end of a run is stored with its job.
  final void Function(CronJob job) _onRecorded;

  final Map<String, CronRunInProgress> _byJob = {};
  bool _isWatching = false;

  bool isRunning(String jobId) => _byJob.containsKey(jobId);

  /// Whether no run may begin or be recorded any more. While closing, every turn
  /// is interrupted. The next start knows better whether the run continues.
  bool get isEnding =>
      _kernel.phase == RuntimePhase.draining ||
      _kernel.phase == RuntimePhase.stopped;

  /// Takes up the runs of the previous process.
  void start() {
    _isWatching = true;
    _kernel.store.cron.unfinishedRuns.forEach(_takeUp);
  }

  /// Stops watching. The runs belong to the prompt service, which ends them.
  void leave() {
    _isWatching = false;
    for (final running in _byJob.values) {
      running.abandon();
    }
    _byJob.clear();
  }

  /// Stops the run of a job. False when it has none.
  Future<bool> stop(String jobId) async {
    final running = _byJob[jobId];
    if (running == null) return false;
    await running.stop();
    await running.ended;
    return true;
  }

  /// Stops the run of a job that was deleted, and records nothing.
  Future<void> drop(String jobId) async {
    final running = _byJob.remove(jobId)?..abandon();
    await running?.stop();
  }

  void launch(CronJob job, CronRun run, {String? extraPrompt}) =>
      unawaited(_launch(job, run, extraPrompt));

  Future<void> _launch(CronJob job, CronRun run, String? extraPrompt) async {
    final running = _byJob[job.id] = CronRunInProgress(_kernel);
    bool isCurrent() => identical(_byJob[job.id], running);
    final result = await _launcher.launch(
      job,
      run,
      extraPrompt: extraPrompt,
      onWatch: (watch) => isCurrent() && running.begin(watch),
      onAdmitted: () async {
        if (running.isStopped) await running.stop();
      },
    );
    if (result != null) {
      _finish(job.id, run.id, result);
    } else if (running.isStopped && isCurrent()) {
      _finish(job.id, run.id, CronResult.stopped(_kernel.say));
    }
  }

  /// Settles a run of the previous process.
  void _takeUp(CronRun run) {
    final job = _kernel.store.cron.find(run.jobId);
    if (job == null) return;
    final sessionId = run.sessionId;
    final hasPrompt =
        sessionId != null &&
        _kernel.sessions.find(sessionId) != null &&
        _kernel.prompts.findSubmission(
              sessionId: sessionId,
              submissionId: run.id,
              by: Principal.system,
            ) !=
            null;
    if (!hasPrompt) return _neverBegan(job, run);
    final settled = CronRunWatch.settledResult(
      _kernel,
      sessionId: sessionId,
      runId: run.id,
    );
    final running = _byJob[job.id] = CronRunInProgress(_kernel);
    if (settled != null) return _finish(job.id, run.id, settled);
    final watch = CronRunWatch(_kernel, sessionId: sessionId, runId: run.id);
    running.begin(watch);
    watch.admitted();
    unawaited(watch.result.then((result) => _finish(job.id, run.id, result)));
  }

  /// The process ended before the prompt was stored, so nothing has happened
  /// yet, and the job is due again.
  void _neverBegan(CronJob job, CronRun run) {
    final now = _kernel.now;
    final cron = _kernel.store.cron;
    _kernel.store.transaction(() {
      cron.endRun(
        run.id,
        status: CronResult.missed,
        now: now,
        error: _kernel.say('The app was closed before the run began.'),
      );
      _kernel.store.cronEvents.giveBack(run.id);
      if (!run.isManual && job.state == CronJobState.active) {
        cron.save(job.copyWith(nextRunAt: now));
      }
    });
  }

  void _finish(String jobId, String runId, CronResult result) {
    // The job may have been deleted meanwhile.
    if (!_isWatching || !isRunning(jobId) || isEnding) return;
    final running = _byJob.remove(jobId);
    if (!result.isSuccess) _endHelpers(runId);
    try {
      _record(jobId, runId, result);
    } on Exception catch (error, stack) {
      // The run stays open in the store; the next start settles it.
      _log.severe('A run could not be recorded', error.runtimeType, stack);
    } finally {
      running?.end();
    }
  }

  /// Nobody reads what the helpers of a run find that has failed or was stopped.
  void _endHelpers(String runId) {
    final sessionId = _kernel.store.cron.findRun(runId)?.sessionId;
    if (sessionId == null) return;
    unawaited(
      _kernel.subagents
          .stopAll(sessionId)
          .onError<Object>(
            (error, stack) => _log.severe(
              'The helpers of a run could not be stopped',
              error.runtimeType,
              stack,
            ),
          ),
    );
  }

  /// The job is read again: the user may have edited it meanwhile.
  void _record(String jobId, String runId, CronResult result) {
    final job = _kernel.store.cron.find(jobId);
    final run = _kernel.store.cron.findRun(runId);
    if (job == null || run == null) return;
    final (:saved, :tell) = recordCronRun(_kernel, job, run, result);
    _onRecorded(saved);
    tell();
  }
}
