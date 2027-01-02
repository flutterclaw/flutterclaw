import 'package:logging/logging.dart';

import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import '../store/subagent_store.dart';
import 'failed_helpers.dart';
import 'parts.dart';
import 'subagent_report.dart';
import 'subagent_tasks.dart';
import 'texts.dart';

final Logger _log = Logger('fc.engine.subagents');

/// What a conversation is told about its subagents: their results, each as a
/// hidden prompt, and that the user ended some of them.
final class SubagentReports {
  const SubagentReports(this._kernel, this._tasks);

  final Kernel _kernel;
  final SubagentTasks _tasks;

  /// The results that [sessionId] has not read to the end.
  List<Admission> unreadIn(String sessionId) => [
    for (final admission in _kernel.store.admissions.open(sessionId))
      if (SubagentTasks.isReport(admission.submissionId)) admission,
  ];

  /// Hands the result to the parent session. The submission id makes a second
  /// attempt harmless. False when it could not be stored.
  Future<bool> handOver(SubagentRow row) async {
    final failures = FailedHelpers(_kernel);
    try {
      failures.note(row);
      await _kernel.prompts.submit(
        PromptSubmission(
          sessionId: row.parentSessionId,
          submissionId: _tasks.reportIdOf(row),
          text: reportOf(
            row,
            deadline: _tasks.deadlineOf(row),
            ending: _tasks.endingOf(
              row,
              isNews: true,
              isLast: failures.areTooMany(row.parentSessionId),
            ),
            now: _kernel.now,
            atWork: _kernel.store.subagents
                .of(row.parentSessionId)
                .where((other) => !other.isOver)
                .length,
          ),
          isHidden: true,
          deliver: row.deliver,
        ),
        by: row.parentPrincipal,
      );
      if (_kernel.phase != RuntimePhase.stopped) {
        _kernel.store.subagents.markReported(row.id);
      }
      return true;
    } on RuntimeRefusal catch (refusal) {
      if (refusal.reason == RefusalReason.runtimeDraining) return true;
      // It was handed over before the process ended, in words that depend on
      // the moment, or the agent is gone. Neither changes.
      if (refusal.reason != RefusalReason.admissionConflict) {
        _log.warning(
          'Nobody takes the result of a subagent: ${refusal.reason.token}',
        );
      }
      _kernel.store.subagents.markReported(row.id);
      return true;
    } on Object catch (error, stack) {
      _log.severe('The result of a subagent is not handed over', error, stack);
      return false;
    }
  }

  /// Takes the results back that [sessionId] has not begun to read. Returns
  /// whose results will not come now, also of those that still work.
  Future<List<SubagentRow>> dropAll(String sessionId) async {
    final waiting = [
      for (final report in unreadIn(sessionId))
        if (report.status == AdmissionStatus.queued) report,
    ];
    final ids = {for (final report in waiting) report.submissionId};
    final dropped = <SubagentRow>[];
    for (final row in _kernel.store.subagents.of(sessionId)) {
      if (!row.wasReported) {
        _kernel.store.subagents.markReported(row.id);
        dropped.add(row);
      } else if (ids.contains(_tasks.reportIdOf(row))) {
        dropped.add(row);
      }
    }
    // All at once, or the next one starts in between.
    await Future.wait(waiting.map(_cancel));
    return dropped;
  }

  Future<void> _cancel(Admission report) async {
    try {
      await _kernel.prompts.cancel(report.id);
    } on RuntimeRefusal catch (refusal) {
      // It is being read by now.
      _log.info('A result stays: ${refusal.reason.token}');
    }
  }

  /// Takes away the results of everything that [turnIds] have started, done or
  /// not. Call it in the transaction that removes these turns. Those that still
  /// work have to be stopped after it. Returns how many results had waited.
  int takeBack(String sessionId, Set<String> turnIds) {
    final store = _kernel.store;
    final gone = {
      for (final row in store.subagents.of(sessionId))
        if (turnIds.contains(row.parentTurnId)) _tasks.reportIdOf(row): row,
    };
    for (final row in gone.values) {
      store.subagents.markReported(row.id);
    }
    final waiting = [
      for (final report in unreadIn(sessionId))
        if (report.status == AdmissionStatus.queued &&
            gone.containsKey(report.submissionId))
          report,
    ];
    if (waiting.isEmpty) return 0;
    for (final report in waiting) {
      store.admissions.settle(
        report.id,
        AdmissionOutcome.cancelled,
        now: _kernel.now,
      );
    }
    // A queue that only held results back must not keep the next message.
    if (store.sessions.frame(sessionId).queueHeld &&
        !store.admissions
            .open(sessionId)
            .any((next) => next.status == AdmissionStatus.queued)) {
      store.sessions.update(sessionId, {'queue_held': 0});
    }
    return waiting.length;
  }

  /// Lets the agent of [sessionId] know that the results of [stopped] do not
  /// come, because it was told that they would. It reads that with its next
  /// turn and starts none for it. Never throws.
  void tellStopped(String sessionId, List<SubagentRow> stopped) {
    try {
      // A running turn may be between a call and its result, where nothing else
      // can stand. A subagent is stopped by others than the user as well.
      if (stopped.isEmpty ||
          _kernel.turns.isRunning(sessionId) ||
          _kernel.store.subagents.ofSession(sessionId) != null) {
        return;
      }
      _kernel.store.messages.append(
        sessionId,
        MessageDraft(
          role: 'user',
          at: _kernel.now,
          text: stoppedNote(stopped),
          displayKind: DisplayKind.hidden,
        ),
      );
    } on Object catch (error, stack) {
      _log.severe('The agent does not know what was stopped', error, stack);
    }
  }
}
