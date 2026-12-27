import 'package:logging/logging.dart';

import '../api/prompt.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import 'texts.dart';
import 'turn_end.dart';
import 'turn_trace.dart';

final Logger _log = Logger('fc.engine.recovery');

/// Decides about the turns an earlier process was running when it ended.
///
/// A turn continues only when that cannot repeat something the user would mind:
/// calls that may have had effects need the user's decision.
final class Recovery {
  const Recovery(this._kernel);

  static const Duration _maxAge = Duration(hours: 1);
  static const int _maxResumes = 2;

  final Kernel _kernel;

  void run() {
    final orphans = _kernel.store.admissions.orphans(
      epoch: _kernel.identity.authorityEpoch,
    );
    for (final orphan in orphans) {
      _kernel.store.transaction(() => _decide(orphan));
    }
    if (orphans.isNotEmpty) {
      _log.info('${orphans.length} turns were cut off by the last shutdown');
    }
  }

  void _decide(Admission orphan) {
    final admissions = _kernel.store.admissions;
    final unfinished = admissions.unfinishedCalls(orphan.id);
    if (unfinished.any((call) => call.hasEffects)) {
      final session = _kernel.store.sessions.require(orphan.sessionId);
      if (session.source == SessionSource.subagent ||
          session.source == SessionSource.cron) {
        // Nobody waits in there to decide. The agent that started a subagent
        // hears about it, and a routine has its list of runs.
        end(orphan, isExplained: true);
      } else {
        admissions.markUnknown(orphan.id);
      }
      return;
    }
    final startedAt = orphan.startedAt;
    final isRecent =
        startedAt != null && _kernel.now.difference(startedAt) < _maxAge;
    final wasSuspended = admissions.isSuspended(orphan.id);
    if (isRecent &&
        (wasSuspended || admissions.resumesOf(orphan.id) < _maxResumes)) {
      admissions.requeue(orphan.id, countsAsCrash: !wasSuspended);
    } else {
      end(orphan, isExplained: true);
    }
  }

  /// Carries out the user's decision about a prompt in the state `unknown`.
  Admission resolve(Admission admission, {required bool retry}) =>
      _kernel.store.transaction(() {
        if (!retry) return end(admission, isExplained: false);
        _reportLostCalls(admission);
        return _kernel.store.admissions.requeue(
          admission.id,
          countsAsCrash: false,
        );
      });

  /// Ends a turn that will not continue. What it had written stays visible, and
  /// with [isExplained] a note offers to go on.
  Admission end(Admission admission, {required bool isExplained}) {
    final store = _kernel.store;
    final turnId = store.admissions.turnIdOf(admission.id);
    if (turnId != null) {
      _reportLostCalls(admission);
      final rows = store.messages.ofTurn(admission.sessionId, turnId);
      final trace = TurnTrace(rows);
      storePartial(
        _kernel,
        sessionId: admission.sessionId,
        turnId: turnId,
        shown: trace.shown,
        partial: '',
        reasoning: trace.shownReasoning,
        fragmentId: trace.fragmentId,
        fragmentText: trace.fragmentText,
        finish: 'interrupted',
      );
      for (final note in store.admissions.takeNotes(admission.id)) {
        store.messages.append(
          admission.sessionId,
          MessageDraft(
            role: 'user',
            at: note.at,
            text: note.text,
            apiText: steerEnvelope(note.text),
            displayKind: DisplayKind.steer,
            turnId: turnId,
          ),
        );
      }
      if (isExplained) {
        store.messages.append(
          admission.sessionId,
          failureNote(
            _kernel,
            failure: 'interrupted',
            text: 'The app was closed before the answer was complete.',
            turnId: turnId,
          ),
        );
      }
    }
    return store.admissions.settle(
      admission.id,
      AdmissionOutcome.interrupted,
      now: _kernel.now,
    );
  }

  /// Stores a result for the calls that were running and may have had effects,
  /// so that they are never run a second time.
  void _reportLostCalls(Admission admission) {
    final store = _kernel.store;
    final turnId = store.admissions.turnIdOf(admission.id);
    for (final call in store.admissions.unfinishedCalls(admission.id)) {
      if (call.hasEffects) {
        store.messages.append(
          admission.sessionId,
          MessageDraft(
            role: 'tool',
            at: _kernel.now,
            text: ToolNote.lost(call.toolName),
            toolCallId: call.callId,
            toolName: call.toolName,
            isError: true,
            effect: ToolEffect.unknown,
            turnId: turnId,
          ),
        );
      }
      store.admissions.markToolFinished(admission.id, call.callId);
    }
  }
}
