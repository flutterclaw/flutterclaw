import 'dart:async';

import 'package:logging/logging.dart';

import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../store/admission_store.dart';
import '../tools/pipeline/untrusted.dart';
import 'corrections.dart';
import 'failed_helpers.dart';
import 'first_conversation.dart';
import 'goals.dart';
import 'interactions.dart';
import 'parts.dart';
import 'recovery.dart';
import 'scheduler.dart';
import 'subagents.dart';

final Logger _log = Logger('fc.engine.prompts');

/// Takes prompts, keeps them on disk and has them answered in order.
final class LocalPrompts implements PromptService, TurnHost {
  LocalPrompts(this._kernel);

  final Kernel _kernel;
  late final Scheduler _scheduler = Scheduler(_kernel);

  @override
  EngineTimings timings = const EngineTimings();

  /// Takes care of the turns the last process left behind, then runs what is
  /// queued.
  void start() {
    Recovery(_kernel).run();
    if (_kernel.subagents case final LocalSubagents subagents) {
      subagents.start();
    }
    _scheduler.start();
  }

  /// Lets the running turns finish for up to [grace] and stops the rest. New
  /// prompts are stored for the next start.
  Future<void> stop(Duration grace) async {
    await _scheduler.stop(grace);
    if (_kernel.subagents case final LocalSubagents subagents) {
      subagents.close();
    }
    if (_kernel.interactions case final LocalInteractions interactions) {
      interactions.close();
    }
  }

  @override
  Future<Admission> submit(
    PromptSubmission prompt, {
    required Principal by,
  }) async {
    if (_kernel.phase == RuntimePhase.stopped) {
      throw const RuntimeRefusal(RefusalReason.runtimeDraining);
    }
    if (prompt.text.trim().isEmpty && prompt.attachments.isEmpty) {
      throw invalid('text', 'The prompt is empty.');
    }
    if (prompt.submissionId.isEmpty) {
      throw invalid('submission_id', 'It must not be empty.');
    }
    final store = _kernel.store;
    // A repeated submission is answered for the session that has it, even if
    // that was reset since.
    final known = findSubmission(
      sessionId: prompt.sessionId,
      submissionId: prompt.submissionId,
      by: by,
    );
    final session = store.sessions.require(
      known?.sessionId ?? store.sessions.resolve(prompt.sessionId),
    );
    if (_kernel.agents.find(session.agentId) == null) {
      throw RuntimeRefusal(
        RefusalReason.notFound,
        field: 'agent',
        detail: 'The agent "${session.agentId}" of this session is gone.',
      );
    }
    // A repeated one has to be the same as before to be recognized, whatever the
    // screen is used for by now.
    final isUnsure = known == null
        ? _mayBeAgent(by)
        : hasUnsureAuthor(store.admissions.promptOf(known.id).context ?? '');
    // Whoever sent it is told that it is here, and does not send it again.
    final admission = store.durable(() {
      final admission = store.admissions.admit(
        prompt.sessionId == session.id && !isUnsure
            ? prompt
            : _with(
                prompt,
                sessionId: session.id,
                context: isUnsure
                    ? [?prompt.context, unsureAuthor].join('\n\n')
                    : prompt.context,
              ),
        id: _kernel.randomId(),
        agentId: session.agentId,
        by: by,
        epoch: _kernel.identity.authorityEpoch,
        now: _kernel.now,
        priority: prompt.interruptAdmissionId == null
            ? session.source == SessionSource.subagent
                  ? PromptPriority.subagent
                  : PromptPriority.normal
            : PromptPriority.urgent,
      );
      if (admission.wasDuplicate || prompt.isHidden) return admission;
      // Somebody who writes again wants the conversation to go on.
      final changes = {
        if (store.sessions.frame(session.id).queueHeld) 'queue_held': 0,
        if (session.isArchived && _isOfOneChat(by)) 'archived': 0,
      };
      if (changes.isNotEmpty) store.sessions.update(session.id, changes);
      return admission;
    });
    if (admission.wasDuplicate) return admission;
    if (FirstConversation.isFromUser(prompt, by)) {
      FirstConversation.hasMet(_kernel, session.agentId);
    }
    _scheduler
      ..unstick(session.id)
      ..announce(session.id);
    final running = _scheduler.turnOf(session.id);
    if (running != null && running.admissionId == prompt.interruptAdmissionId) {
      _scheduler.slotOf(session.id)?.stop(StopReason.newMessage);
    }
    _scheduler.poke();
    return admission;
  }

  /// Whether what [by] writes belongs in the list of chats again after that was
  /// archived. Not in a group: a busy one would come back every time.
  static bool _isOfOneChat(Principal by) => switch (by.surface) {
    Surface.app || Surface.client || Surface.directMessage => true,
    Surface.group ||
    Surface.peer ||
    Surface.scheduled ||
    Surface.subagent => false,
  };

  /// Whether an agent that operates the screen could be the one who writes. It
  /// has the accounts of the owner there and not those of others.
  bool _mayBeAgent(Principal by) =>
      (by.canApprove || by.isOwnerInGroup || by.isOnThisPhone) &&
      switch (_kernel.interactions) {
        final LocalInteractions interactions => interactions.mayBeAgent(by),
        _ => false,
      };

  static PromptSubmission _with(
    PromptSubmission prompt, {
    required String sessionId,
    required String? context,
  }) => PromptSubmission(
    sessionId: sessionId,
    submissionId: prompt.submissionId,
    text: prompt.text,
    attachments: prompt.attachments,
    context: context,
    model: prompt.model,
    effort: prompt.effort,
    isHidden: prompt.isHidden,
    interruptAdmissionId: prompt.interruptAdmissionId,
    externalId: prompt.externalId,
    authorName: prompt.authorName,
    maxTurns: prompt.maxTurns,
    deliver: prompt.deliver,
    isDeliveryApproved: prompt.isDeliveryApproved,
    displayText: prompt.displayText,
  );

  @override
  Future<Admission?> beginFirstConversation(
    String agentId, {
    String? sessionId,
  }) => FirstConversation(_kernel).begin(agentId, sessionId: sessionId);

  @override
  Admission? find(String admissionId) =>
      _kernel.store.admissions.find(admissionId);

  @override
  Admission? findSubmission({
    required String sessionId,
    required String submissionId,
    required Principal by,
  }) => _kernel.store.sessions
      .chainOf(sessionId)
      .map(
        (id) => _kernel.store.admissions.findSubmission(
          sessionId: id,
          submissionId: submissionId,
          principalId: by.id,
        ),
      )
      .nonNulls
      .firstOrNull;

  @override
  bool hasTaken({
    required String sessionId,
    required String submissionId,
    required Principal by,
  }) {
    final store = _kernel.store;
    return store.sessions
        .chainOf(sessionId)
        .any(
          (id) =>
              store.admissions.findSubmission(
                    sessionId: id,
                    submissionId: submissionId,
                    principalId: by.id,
                  ) !=
                  null ||
              store.admissions
                  .open(id)
                  .any(
                    (admission) => store.admissions
                        .notesOf(admission.id)
                        .any(
                          (note) =>
                              note.by.id == by.id &&
                              note.submissionId == submissionId,
                        ),
                  ) ||
              store.messages.hasSubmission(id, submissionId),
        );
  }

  @override
  Future<Admission> cancel(String admissionId) async {
    final store = _kernel.store;
    final admission = store.admissions.require(admissionId);
    if (admission.outcome == AdmissionOutcome.cancelled) return admission;
    if (admission.status != AdmissionStatus.queued) {
      throw RuntimeRefusal(
        RefusalReason.admissionStarted,
        detail: 'The prompt has started already.',
        generation: admission.generation,
      );
    }
    final sessionId = admission.sessionId;
    final cancelled = store.transaction(() {
      final cancelled = store.admissions.turnIdOf(admissionId) == null
          ? store.admissions.settle(
              admissionId,
              AdmissionOutcome.cancelled,
              now: _kernel.now,
            )
          // It had begun before the app was closed, and waited to go on.
          : Recovery(_kernel).end(admission, isExplained: false);
      if (store.sessions.frame(sessionId).queueHeld &&
          !store.admissions.open(sessionId).any(_isQueued)) {
        store.sessions.update(sessionId, {'queue_held': 0});
      }
      return cancelled;
    });
    announce(sessionId);
    return cancelled;
  }

  @override
  Future<Admission> sendNext(String admissionId) async {
    final store = _kernel.store;
    final admission = store.admissions.require(admissionId);
    if (admission.status == AdmissionStatus.started) return admission;
    if (admission.status != AdmissionStatus.queued) {
      throw RuntimeRefusal(
        RefusalReason.admissionStarted,
        detail: 'The prompt is over.',
        generation: admission.generation,
      );
    }
    final sessionId = admission.sessionId;
    final sent = store.transaction(() {
      if (store.sessions.frame(sessionId).queueHeld) {
        store.sessions.update(sessionId, {'queue_held': 0});
      }
      return store.admissions.putFirst(
        admissionId,
        atLeast: PromptPriority.picked,
      );
    });
    _scheduler
      ..unstick(sessionId)
      ..announce(sessionId);
    if (_scheduler.turnOf(sessionId) != null) {
      _scheduler.slotOf(sessionId)?.stop(StopReason.newMessage);
    }
    _scheduler.poke();
    return sent;
  }

  static bool _isQueued(Admission admission) =>
      admission.status == AdmissionStatus.queued;

  @override
  Future<void> interrupt(
    String sessionId, {
    int? generation,
    bool holdQueue = true,
    StopReason reason = StopReason.user,
  }) async {
    final slot = _scheduler.slotOf(sessionId);
    final turn = slot?.turn;
    if (slot == null || (turn?.isOver ?? false)) {
      if (reason == StopReason.user) await Goals(_kernel).stop(sessionId);
      return;
    }
    _checkGeneration(sessionId, generation, turn?.claim.admission.generation);
    if (holdQueue) {
      if (turn == null) {
        slot.holdsQueue = true;
      } else {
        _scheduler.holdQueue(sessionId);
      }
    }
    final subagents = switch (_kernel.subagents) {
      final LocalSubagents all when reason == StopReason.user => all,
      _ => null,
    };
    final stopped = turn == null ? null : subagents?.stopAllOf(turn.turnId);
    slot.stop(reason);
    await slot.done;
    if (stopped != null) subagents?.tellStopped(sessionId, stopped);
  }

  @override
  Future<bool> stopHelpers(String sessionId) async {
    _kernel.store.sessions.require(sessionId);
    // Before the results are gone that it waits for.
    await Goals(_kernel).stop(sessionId);
    return _kernel.subagents.dropAll(sessionId);
  }

  void _checkGeneration(String sessionId, int? expected, int? running) {
    if (expected == null || expected == running) return;
    throw RuntimeRefusal(
      RefusalReason.staleGeneration,
      detail: 'Another turn runs by now.',
      generation: running ?? _kernel.store.sessions.find(sessionId)?.generation,
    );
  }

  @override
  Future<void> resumeQueue(String sessionId) async {
    final sessions = _kernel.store.sessions..require(sessionId);
    final wasHeld = isQueueHeld(sessionId);
    if (sessions.frame(sessionId).queueHeld) {
      sessions.update(sessionId, {'queue_held': 0});
    }
    _scheduler.unstick(sessionId);
    if (wasHeld) announce(sessionId);
    _scheduler.poke();
  }

  @override
  Future<SteerReceipt> steer(
    String sessionId,
    String text, {
    required Principal by,
    int? generation,
  }) async => _note(sessionId, text, by: by, generation: generation);

  @override
  Future<bool> correct(
    PromptSubmission prompt, {
    required Principal by,
    String? about,
  }) async {
    final store = _kernel.store;
    final sessionId = store.sessions.resolve(prompt.sessionId);
    final turn = _scheduler.turnOf(sessionId);
    if (turn == null ||
        _mayBeAgent(by) ||
        !mayCorrect(_kernel, turn, prompt: prompt, by: by)) {
      return false;
    }
    store.durable(
      () => store.admissions.addNote(
        turn.admissionId,
        TurnNote(
          text: prompt.text,
          by: by,
          at: _kernel.now,
          submissionId: prompt.submissionId,
          prompt: prompt,
          about: about,
        ),
      ),
    );
    return true;
  }

  @override
  Future<SteerReceipt> redirect(
    String sessionId,
    String text, {
    required Principal by,
    int? generation,
  }) async {
    final receipt = _note(sessionId, text, by: by, generation: generation);
    final turn = _scheduler.turnOf(sessionId);
    if (receipt.accepted && turn != null) {
      // While tools run there is no answer to drop: the note waits for them.
      if (turn.interruptibleCall case final call?) {
        turn.isRedirected = true;
        call.cancel('redirected');
      }
    }
    return receipt;
  }

  SteerReceipt _note(
    String sessionId,
    String text, {
    required Principal by,
    required int? generation,
  }) {
    _kernel.store.sessions.require(sessionId);
    if (text.trim().isEmpty) throw invalid('text', 'The note is empty.');
    final turn = _scheduler.turnOf(sessionId);
    final current = turn?.claim.admission.generation;
    final refusal = turn == null
        ? 'not_running'
        : generation != null && generation != current
        ? RefusalReason.staleGeneration.token
        // As a prompt of its own it is marked, which a note cannot be.
        : !_maySteer(by, turn.by) || _mayBeAgent(by)
        ? RefusalReason.permissionDenied.token
        : null;
    final submissionId = refusal == null ? _kernel.randomId() : null;
    if (submissionId != null) {
      addNote(sessionId, text, by: by, submissionId: submissionId);
    }
    return SteerReceipt(
      accepted: refusal == null,
      text: text,
      generation: current,
      detail: refusal,
      submissionId: submissionId,
    );
  }

  /// A note acts with the rights of the running turn. Neither somebody else in a
  /// group nor a client that may not approve must borrow those of the owner.
  static bool _maySteer(Principal by, Principal running) =>
      by.id == running.id ||
      by.surface == Surface.app ||
      by.surface == Surface.client &&
          (by.canApprove || !running.canApprove && !running.isOwnerInGroup);

  @override
  Future<Admission> resolveUnknown(
    String admissionId, {
    required bool retry,
  }) async {
    final admission = _kernel.store.admissions.require(admissionId);
    // A second answer finds the prompt decided and gets its state.
    if (admission.status != AdmissionStatus.unknown) return admission;
    final sessions = _kernel.store.sessions;
    final decided = _kernel.store.transaction(() {
      // The queue may be held since before the app was closed. Somebody who wants
      // the prompt again wants it to run.
      if (retry && sessions.frame(admission.sessionId).queueHeld) {
        sessions.update(admission.sessionId, {'queue_held': 0});
      }
      return Recovery(_kernel).resolve(admission, retry: retry);
    });
    _log.info('A cut-off turn was ${retry ? 'continued' : 'ended'}');
    announce(admission.sessionId);
    _scheduler
      ..unstick(admission.sessionId)
      ..poke();
    return decided;
  }

  @override
  LiveTurn? liveOf(String sessionId) =>
      _scheduler.slotOf(sessionId)?.turn?.feed.live;

  @override
  bool isRunning(String sessionId) => _scheduler.turnOf(sessionId) != null;

  @override
  Future<T> holding<T>(String sessionId, Future<T> Function() body) =>
      _scheduler.holding(sessionId, body);

  @override
  bool isHeld(String sessionId) => _scheduler.isHeld(sessionId);

  @override
  Set<String> get held => _scheduler.held;

  @override
  bool isQueueHeld(String sessionId) => _scheduler.isQueueHeld(sessionId);

  @override
  Future<MutationReceipt> compactNow(
    String sessionId,
    CompactSession change, {
    void Function(MutationReceipt receipt)? onCommit,
  }) => _scheduler.compactNow(sessionId, change, onCommit: onCommit);

  @override
  bool addNote(
    String sessionId,
    String text, {
    required Principal by,
    String? submissionId,
  }) {
    final turn = _scheduler.turnOf(sessionId);
    if (turn == null) return false;
    _kernel.store.admissions.addNote(
      turn.admissionId,
      TurnNote(text: text, by: by, at: _kernel.now, submissionId: submissionId),
    );
    FailedHelpers(_kernel).forget(sessionId);
    return true;
  }

  @override
  void endTime(String sessionId) => _scheduler.turnOf(sessionId)?.endTime();

  @override
  void leavePlace(String sessionId) => _scheduler.leavePlace(sessionId);

  @override
  Future<void> takePlace(String sessionId) => _scheduler.takePlace(sessionId);

  @override
  void announce(String sessionId) => _scheduler.announce(sessionId);

  @override
  void poke() => _scheduler.poke();
}
