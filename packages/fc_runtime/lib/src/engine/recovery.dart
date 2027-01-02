import 'package:logging/logging.dart';

import '../api/channel.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import '../store/state_store.dart';
import 'corrections.dart';
import 'goals.dart';
import 'parts.dart';
import 'texts.dart';
import 'titles.dart';
import 'turn_end.dart';
import 'turn_stop.dart';
import 'turn_trace.dart';

final Logger _log = Logger('fc.engine.recovery');

/// The result of a call that was running when the process ended, or that nobody
/// has heard of since.
MessageDraft lostResult(
  Kernel kernel, {
  required String callId,
  required String toolName,
  required String? turnId,
}) => MessageDraft(
  role: 'tool',
  at: kernel.now,
  text: ToolNote.lost(toolName),
  toolCallId: callId,
  toolName: toolName,
  isError: true,
  effect: ToolEffect.unknown,
  turnId: turnId,
);

/// Decides about the turns an earlier process was running when it ended.
///
/// A turn continues only when that cannot repeat something the user would mind:
/// calls that may have had effects need the user's decision.
final class Recovery {
  const Recovery(this._kernel);

  static const Duration _maxAge = Duration(hours: 1);

  /// The same for a person who wrote in a messenger. They still wait for their
  /// answer when the phone was off for a night, and cannot ask it to go on.
  static const Duration _maxAgeInMessenger = Duration(hours: 24);

  /// A turn that only waited, for the phone or for the network, would have gone
  /// on after as long in a process that lives.
  static const Duration _maxAgeWhenSuspended = Duration(hours: 6);
  static const int _maxResumes = 2;

  final Kernel _kernel;

  /// Decides about all of them. Throws when the store cannot be written; the
  /// next start decides then.
  void run() {
    _kernel.store.sessions.deleteTemporary();
    if (_kernel.store.isCopy) _kernel.store.transaction(_settleCopy);
    final orphans = _kernel.store.admissions.orphans(
      epoch: _kernel.identity.authorityEpoch,
    );
    for (final orphan in orphans) {
      try {
        _kernel.store.transaction(() => _decide(orphan));
      } on Object catch (error, stack) {
        if (StateStore.isTemporary(error)) rethrow;
        // One damaged conversation must not keep the app from starting.
        _log.severe('A cut-off turn cannot be read', error, stack);
        _kernel.store.admissions.settle(
          orphan.id,
          AdmissionOutcome.failed,
          now: _kernel.now,
        );
      }
    }
    if (orphans.isNotEmpty) {
      _log.info('${orphans.length} turns were cut off by the last shutdown');
    }
  }

  /// What was under way in a copy has gone on where the copy was made. Turns end
  /// here, and what waited goes on only when the user says so.
  void _settleCopy() {
    final store = _kernel.store;
    store.subagents.closeAll();
    for (final id in store.admissions.openSessions()) {
      final session = store.sessions.require(id);
      // In the others nobody sees that something waits.
      final hasUser =
          session.chatId == null &&
          session.source != SessionSource.subagent &&
          session.source != SessionSource.cron;
      var waits = false;
      for (final admission in store.admissions.open(id)) {
        final hasBegun = store.admissions.turnIdOf(admission.id) != null;
        if (admission.status == AdmissionStatus.unknown) {
          continue;
        } else if (!hasBegun && hasUser) {
          waits = true;
        } else if (!hasUser || !_hadEffects(admission)) {
          end(admission, isExplained: true);
        }
      }
      if (waits) store.sessions.update(id, {'queue_held': 1});
    }
  }

  bool _hadEffects(Admission admission) => _kernel.store.admissions
      .unfinishedCalls(admission.id)
      .any((call) => call.hasEffects);

  void _decide(Admission orphan) {
    final admissions = _kernel.store.admissions;
    if (_hadEffects(orphan)) {
      final session = _kernel.store.sessions.require(orphan.sessionId);
      if (session.source == SessionSource.subagent ||
          session.source == SessionSource.cron) {
        // Nobody waits in there to decide. The agent that started a subagent
        // hears about it, and a routine has its list of runs.
        end(orphan, isExplained: true);
      } else {
        // Whoever wrote them cannot decide from a messenger, and would wait.
        returnCorrections(_kernel, orphan);
        admissions.markUnknown(orphan.id);
        Goals(_kernel).lost(orphan, isTold: true);
        _tellWriter(orphan);
      }
      return;
    }
    final startedAt = orphan.startedAt;
    final wasSuspended = admissions.isSuspended(orphan.id);
    final maxAge = _isFromMessenger(orphan)
        ? _maxAgeInMessenger
        : wasSuspended
        ? _maxAgeWhenSuspended
        : _maxAge;
    final isRecent =
        startedAt != null && _kernel.now.difference(startedAt) < maxAge;
    if (isRecent &&
        (wasSuspended || admissions.resumesOf(orphan.id) < _maxResumes)) {
      admissions.requeue(orphan.id, countsAsCrash: !wasSuspended);
    } else {
      returnCorrections(_kernel, orphan);
      end(orphan, isExplained: true);
      _tellWriter(orphan);
    }
  }

  bool _isFromMessenger(Admission admission) {
    final admissions = _kernel.store.admissions;
    final prompt = admissions.promptOf(admission.id);
    return prompt.deliver != null &&
        !prompt.isHidden &&
        admissions.principalOf(admission.id).surface == Surface.directMessage;
  }

  /// Whoever wrote in a messenger sees nothing of the app and would wait for
  /// ever.
  void _tellWriter(Admission admission) {
    if (!_isFromMessenger(admission)) return;
    final admissions = _kernel.store.admissions;
    final isOwner = admissions.principalOf(admission.id).canApprove;
    _kernel.deliveries.enqueueNow(
      OutgoingMessage(
        target: admissions.promptOf(admission.id).deliver!,
        text: isOwner
            ? _kernel.say('The app was closed before the answer was complete.')
            : _kernel.say(
                'Something went wrong and I could not answer. Try again in a '
                'moment.',
              ),
      ),
      sessionId: admission.sessionId,
      admissionId: admission.id,
    );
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

  /// Ends the turns of a session that were cut off and wait to go on, or for
  /// the user's decision, if any of their messages is [fromMessageId] or a later
  /// one. Call it before those messages are taken away: a turn that went on
  /// without them would do again what it did already. Returns how many there
  /// were.
  int abandon(String sessionId, {int fromMessageId = 0}) {
    final store = _kernel.store;
    var ended = 0;
    for (final admission in store.admissions.open(sessionId)) {
      final turnId = store.admissions.turnIdOf(admission.id);
      if (turnId == null) continue;
      final isTouched = store.messages
          .ofTurn(sessionId, turnId)
          .any(
            (row) =>
                row.message.id >= fromMessageId &&
                // A summary is newer than the messages around it.
                row.message.displayKind != DisplayKind.compaction,
          );
      if (!isTouched) continue;
      end(admission, isExplained: false);
      ended++;
    }
    return ended;
  }

  /// Ends a turn that will not continue. What it had written stays visible, and
  /// with [isExplained] a note offers to go on.
  Admission end(Admission admission, {required bool isExplained}) {
    final store = _kernel.store;
    final turnId = store.admissions.turnIdOf(admission.id);
    if (turnId != null) {
      _reportLostCalls(admission);
      final rows = store.messages.ofTurn(admission.sessionId, turnId);
      final trace = TurnTrace(rows);
      final isNews = !isAnsweredInMessenger(
        store.admissions.promptOf(admission.id),
        by: store.admissions.principalOf(admission.id),
      );
      final partialId = storePartial(
        _kernel,
        sessionId: admission.sessionId,
        turnId: turnId,
        shown: trace.shown,
        partial: '',
        reasoning: trace.shownReasoning,
        fragmentId: trace.fragmentId,
        fragmentText: trace.fragmentText,
        finish: 'interrupted',
        isNews: isNews,
      );
      final hasWords =
          isExplained ||
          partialId != null ||
          markStopped(
                _kernel,
                sessionId: admission.sessionId,
                turnId: turnId,
              ) ==
              null;
      final notes = store.admissions.takeNotes(admission.id);
      for (final note in notes) {
        store.messages.append(
          admission.sessionId,
          noteRow(note, turnId: turnId),
        );
      }
      if (!isExplained && (!hasWords || notes.isNotEmpty)) {
        final isRightAbove =
            trace.isRequestInSight &&
            !trace.wasOvertaken(
              store.messages.history(admission.sessionId),
              turnId,
            );
        closeRequest(
          _kernel,
          sessionId: admission.sessionId,
          turnId: turnId,
          earlier: isRightAbove
              ? null
              : store.admissions.promptOf(admission.id).text,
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
          isNews: isNews,
        );
        Titles(_kernel).nameByOpening(admission.sessionId);
      }
    }
    Goals(_kernel).lost(admission, isTold: isExplained);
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
          lostResult(
            _kernel,
            callId: call.callId,
            toolName: call.toolName,
            turnId: turnId,
          ),
        );
      }
      store.admissions.markToolFinished(admission.id, call.callId);
    }
  }
}
