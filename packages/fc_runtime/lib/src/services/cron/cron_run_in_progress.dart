import 'dart:async';

import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/refusal.dart';
import '../../kernel/kernel.dart';
import 'cron_run_watch.dart';

/// A run from the moment it is decided until it is recorded.
final class CronRunInProgress {
  CronRunInProgress(this._kernel);

  final Kernel _kernel;
  final Completer<void> _ended = Completer();
  CronRunWatch? _watch;

  /// Whether somebody stopped it.
  bool get isStopped => _isStopped;
  bool _isStopped = false;

  /// Completes when the run is recorded, or when nobody follows it any more.
  Future<void> get ended => _ended.future;

  /// Takes the [watch] of the run once it has a session. Returns false when it
  /// was stopped before that.
  bool begin(CronRunWatch watch) {
    if (_isStopped) return false;
    _watch = watch;
    return true;
  }

  /// Stops the turn, or takes the prompt out of the queue when its turn has not
  /// come yet. Call it again when the prompt was stored only afterwards.
  Future<void> stop() async {
    _isStopped = true;
    final watch = _watch;
    if (watch == null) return;
    final admission = _kernel.prompts.findSubmission(
      sessionId: watch.sessionId,
      submissionId: watch.runId,
      by: Principal.system,
    );
    if (admission?.status == AdmissionStatus.queued) {
      try {
        await _kernel.prompts.cancel(admission!.id);
        return;
      } on RuntimeRefusal catch (refusal) {
        if (refusal.reason != RefusalReason.admissionStarted) rethrow;
      }
    }
    await _kernel.prompts.interrupt(
      admission?.sessionId ?? watch.sessionId,
      holdQueue: false,
    );
    // Its turn is over, and it only waits for its helpers.
    if (_kernel.subagents.isAwaited(watch.sessionId)) {
      await _kernel.subagents.stopAll(watch.sessionId);
      watch.stopped();
    }
  }

  /// Follows the run no longer.
  void abandon() {
    _watch?.close();
    end();
  }

  void end() {
    if (!_ended.isCompleted) _ended.complete();
  }
}
