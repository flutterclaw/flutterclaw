import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/energy.dart';
import '../api/event.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import 'compactor.dart';
import 'failed_helpers.dart';
import 'feed.dart';
import 'joined_prompts.dart';
import 'lease_keeper.dart';
import 'notices.dart';
import 'parts.dart';
import 'resumption.dart';
import 'subagent_tasks.dart';
import 'titles.dart';
import 'turn.dart';
import 'turn_runner.dart';
import 'turn_slot.dart';
import 'turn_stop.dart';
import 'turn_trace.dart';
import 'unattended.dart';
import 'user_message.dart';

final Logger _log = Logger('fc.engine.scheduler');

/// Decides which prompts run now, and runs them.
final class Scheduler {
  Scheduler(this._kernel);

  final Kernel _kernel;
  late final Compactor _compactor = Compactor(_kernel);
  late final Titles _titles = Titles(_kernel);

  final Map<String, TurnSlot> _slots = {};

  /// Sessions whose history is being rewritten.
  final Set<String> _held = {};

  /// Sessions whose prompt could not be started because of an error, or whose
  /// queue could not be held in the store. They wait for the next prompt, or
  /// until the user lets them go on, instead of failing in a loop.
  final Set<String> _stuck = {};

  /// Turns that ended while the store could not be written.
  final Map<String, AdmissionOutcome> _unsettled = {};
  final Set<Future<void>> _errands = {};
  final CancelToken _closing = CancelToken();
  StreamSubscription<EnergyState>? _energy;

  /// The running turn of a session, if it has not ended.
  Turn? turnOf(String sessionId) => switch (_slots[sessionId]?.turn) {
    final turn? when !turn.isOver => turn,
    _ => null,
  };

  TurnSlot? slotOf(String sessionId) => _slots[sessionId];

  void start() {
    _kernel.phase = RuntimePhase.ready;
    _energy = _kernel.energy.changes.listen((_) => poke());
    poke();
  }

  /// Waits for the running turns, stops those that take longer than [grace] and
  /// starts nothing new.
  Future<void> stop(Duration grace) async {
    _kernel.phase = RuntimePhase.draining;
    unawaited(_energy?.cancel());
    if (_present.isNotEmpty && grace > Duration.zero) {
      final isOver = Completer<void>();
      final limit = Timer(grace, isOver.complete);
      await Future.any([
        isOver.future,
        Future.wait([for (final slot in _present) slot.done]),
      ]);
      limit.cancel();
    }
    for (final slot in [..._slots.values]) {
      slot.stop(StopReason.shutdown);
    }
    _titles.close();
    _closing.cancel(describeStop(StopReason.shutdown));
    await Future.wait([for (final slot in _slots.values) slot.done]);
    await Future.wait([..._errands]);
    _settleLeftovers();
    _kernel.phase = RuntimePhase.stopped;
  }

  /// Sessions that may run at the same time.
  int get _limit => _kernel.energy.state.limits.sessions;

  /// One slot always stays free of subagents, so that the user is not kept
  /// waiting by work they handed out. Subagents of subagents count like all
  /// others; the one that started them has no slot while it waits.
  int get _subagentLimit => _kernel
      .setting<int>('delegation.max_concurrent_children', 2)
      .clamp(1, _limit - 1);

  /// The sessions that count, which those that only wait do not.
  Iterable<TurnSlot> get _present =>
      _slots.values.where((slot) => !slot.isAway);

  bool _hasPlace({required bool isSubagent}) =>
      _present.length < _limit &&
      (!isSubagent ||
          _present.where((slot) => slot.isSubagent).length < _subagentLimit);

  /// Gives the place of a turn to others while it waits for something outside of
  /// the phone. Ask for one again with [takePlace].
  void leavePlace(String sessionId) {
    _slots[sessionId]?.isAway = true;
    poke();
  }

  /// Returns when the turn may go on, before anything that has not begun.
  Future<void> takePlace(String sessionId) async {
    final slot = _slots[sessionId];
    if (slot == null || !slot.isAway) return;
    final place = slot.returning = Completer<void>();
    poke();
    await slot.cancel.race(place.future);
  }

  /// Starts as many turns as there are free slots.
  void poke() {
    if (_kernel.phase != RuntimePhase.ready) return;
    _settleLeftovers();
    for (final slot in _slots.values) {
      final place = slot.returning;
      if (place == null || !_hasPlace(isSubagent: slot.isSubagent)) continue;
      slot
        ..isAway = false
        ..returning = null;
      place.complete();
    }
    if (_present.length >= _limit) return;
    final limits = _kernel.energy.state.limits;
    for (final id in _kernel.store.admissions.runnableSessions()) {
      if (_present.length >= _limit) return;
      if (_slots.containsKey(id) || _held.contains(id) || _stuck.contains(id)) {
        continue;
      }
      if (!limits.runsUnattended && isUnattended(_kernel, id)) continue;
      final isSubagent =
          _kernel.store.sessions.require(id).source == SessionSource.subagent;
      if (!_hasPlace(isSubagent: isSubagent)) continue;
      _open(TurnSlot(id, isSubagent: isSubagent));
    }
  }

  void unstick(String sessionId) => _stuck.remove(sessionId);

  void _open(TurnSlot slot) {
    _slots[slot.sessionId] = slot;
    slot.done = _run(slot).whenComplete(() {
      _slots.remove(slot.sessionId);
      poke();
    });
  }

  Future<void> _run(TurnSlot slot) async {
    final lease = LeaseKeeper(_kernel);
    try {
      try {
        await lease.take(slot.cancel);
      } on CancelledException {
        // Stopped before it began. The message still enters the conversation,
        // as an interrupted turn, unless the process is about to end: then it
        // stays in the queue.
        if (slot.stopReason == StopReason.shutdown) return;
      }
      if (_held.contains(slot.sessionId)) {
        // The prompt stays in the queue. After Stop it must not start by itself.
        if (slot.holdsQueue) {
          holdQueue(slot.sessionId);
          announce(slot.sessionId);
        }
        return;
      }
      final claimed = _claim(slot, lease);
      if (claimed == null) return;
      final (:turn, :resumption) = claimed;
      slot.turn = turn;
      lease.onChange = ({required isSuspended}) {
        if (!turn.isOver) _markSuspended(turn, isSuspended: isSuspended);
      };
      final end = _kernel.events.turnOf(turn.admissionId)..ignore();
      _announceStart(turn, resumption);
      await TurnRunner(
        turn,
        _compactor,
      ).run(openCalls: resumption?.openCalls ?? const []);
      _afterwards(turn, await end);
    } on Object catch (error, stack) {
      if (slot.turn == null) {
        _log.severe('A prompt could not be started', error, stack);
        _stuck.add(slot.sessionId);
        announce(slot.sessionId);
      } else {
        _log.severe('The work after a turn failed', error, stack);
      }
    } finally {
      lease.release();
    }
  }

  void _markSuspended(Turn turn, {required bool isSuspended}) {
    markSuspended(_kernel, turn.admissionId, isSuspended: isSuspended);
    isSuspended
        ? turn.feed.status(
            'suspended',
            _kernel.say('Waiting until the phone lets the app continue'),
          )
        : turn.feed.clearWaiting();
  }

  /// Marks the next prompt as started and stores the user's message, both or
  /// neither. Null when there is nothing to start any more.
  ({Turn turn, Resumption? resumption})? _claim(
    TurnSlot slot,
    LeaseKeeper lease,
  ) {
    final store = _kernel.store;
    return store.transaction(() {
      final claimed = store.admissions.claimNext(
        slot.sessionId,
        epoch: _kernel.identity.authorityEpoch,
        turnId: _kernel.randomId(),
        now: _kernel.now,
      );
      if (claimed == null) return null;
      final trace = claimed.isResume
          ? TurnTrace(store.messages.ofTurn(slot.sessionId, claimed.turnId))
          : null;
      final claim = switch (trace) {
        // What waits behind a turn that is stopped already is not part of it.
        null when slot.stopReason != null => claimed,
        null => withWhatFollows(_kernel, claimed),
        TurnTrace(:final request) => asItBegan(claimed, request),
      };
      if (trace == null && !SubagentTasks.isReport(claim.prompt.submissionId)) {
        FailedHelpers(_kernel).forget(slot.sessionId);
      }
      final session = store.sessions.require(slot.sessionId);
      // Another agent has other rights and other memories.
      final agent = requireAgent(_kernel, session.agentId);
      final messageId =
          trace?.userMessageId ??
          store.messages.append(
            session.id,
            userMessage(
              _kernel,
              session: session,
              agent: agent,
              prompt: claim.prompt,
              by: claim.by,
              turnId: claim.turnId,
            ),
          );
      if (slot.holdsQueue) _storeHold(session.id);
      final feed = TurnFeed(_kernel, claim, segment: trace?.segments ?? 0);
      final turn = Turn(
        _kernel,
        claim: claim,
        session: session,
        agent: agent,
        lease: lease,
        cancel: slot.cancel,
        feed: feed,
        userMessageId: messageId,
        parentPrincipal: store.subagents.ofSession(session.id)?.parentPrincipal,
      )..stopReason = slot.stopReason;
      if (trace == null) turn.exchange = _kernel.calls.join(turn);
      final resumption = trace == null ? null : Resumption(turn, trace);
      resumption?.prepare(request: claim.prompt.text);
      return (turn: turn, resumption: resumption);
    });
  }

  void _announceStart(Turn turn, Resumption? resumption) {
    announce(turn.sessionId);
    turn.feed.started(
      userMessageId: turn.userMessageId,
      modelCalls: turn.modelCalls,
    );
    resumption?.announce();
    final energy = _kernel.energy.state;
    if (energy.level == EnergyLevel.paused) {
      // It runs, because somebody asked for it, but it may be cut short.
      turn.feed.status(energy.reason.token, energy.reason.words(_kernel.say));
    }
    // A client that saw nothing of the earlier process gets what it had shown.
    turn.feed
      ..text(turn.shown)
      ..reasoning(turn.shownReasoning);
  }

  void _afterwards(Turn turn, TurnCompleted end) {
    if (_isUnsettled(turn.admissionId)) {
      _unsettled[turn.admissionId] = switch (end.status) {
        TurnStatus.interrupted => AdmissionOutcome.interrupted,
        _ => AdmissionOutcome.failed,
      };
    }
    // The last turn of a goal is the one to come back for.
    if (!turn.goesOn) noticeTurnEnd(_kernel, turn.claim, end);
    if (end.status == TurnStatus.complete) {
      late final Future<void> errand;
      errand = _titles
          .name(turn.sessionId, turn.models)
          .whenComplete(() => _errands.remove(errand));
      _errands.add(errand);
    } else {
      _titles.nameByOpening(turn.sessionId);
    }
  }

  bool _isUnsettled(String admissionId) {
    try {
      return _kernel.store.admissions.find(admissionId)?.status ==
          AdmissionStatus.started;
    } on Object catch (error, stack) {
      _log.severe('The state of a prompt cannot be read', error, stack);
      return true;
    }
  }

  void _settleLeftovers() {
    final admissions = _kernel.store.admissions;
    for (final MapEntry(key: id, value: outcome) in {..._unsettled}.entries) {
      try {
        // Its session can be deleted by now, and the prompt with it.
        final settled = admissions.find(id) == null
            ? null
            : admissions.settle(id, outcome, now: _kernel.now);
        _unsettled.remove(id);
        if (settled != null) announce(settled.sessionId);
      } on Object catch (error, stack) {
        _log.severe('The store still cannot be written', error, stack);
      }
    }
  }

  bool isQueueHeld(String sessionId) =>
      _kernel.store.sessions.frame(sessionId).queueHeld ||
      (_stuck.contains(sessionId) && _hasQueued(sessionId));

  bool _hasQueued(String sessionId) => _kernel.store.admissions
      .open(sessionId)
      .any((admission) => admission.status == AdmissionStatus.queued);

  /// Whether a turn has notes that wait for an answer when it stops.
  bool _hasCorrections(String sessionId) {
    final admissions = _kernel.store.admissions;
    return admissions
        .open(sessionId)
        .expand((admission) => admissions.notesOf(admission.id))
        .any((note) => note.prompt != null);
  }

  /// Makes the prompts behind a stopped turn wait. Does nothing without any.
  /// Never throws: the turn has to stop also when nothing can be stored.
  void holdQueue(String sessionId) {
    try {
      _storeHold(sessionId);
    } on Object catch (error, stack) {
      _log.severe('A queue could not be held', error, stack);
      _stuck.add(sessionId); // It waits as long as this process lives.
    }
  }

  void _storeHold(String sessionId) {
    if (!_hasQueued(sessionId) && !_hasCorrections(sessionId)) return;
    _kernel.store.sessions.update(sessionId, {'queue_held': 1});
  }

  /// Tells everybody about the queue and the state of a session. Never throws:
  /// it follows a change that is stored already.
  void announce(String sessionId) {
    final store = _kernel.store;
    final SessionRecord? before;
    try {
      before = store.sessions.find(sessionId);
    } on Object catch (error, stack) {
      _log.severe('The state of a session cannot be read', error, stack);
      return;
    }
    if (before == null) return;
    _kernel.events.emit((cursor) {
      // Read when it is delivered, so that it is never older than a snapshot
      // that was taken before it.
      final now = store.sessions.find(sessionId);
      return SessionStateChanged(
        cursor: cursor,
        at: _kernel.now,
        agentId: before!.agentId,
        sessionId: sessionId,
        session: now ?? before,
        pending: store.admissions.open(sessionId),
        queueHeld: now != null && isQueueHeld(sessionId),
      );
    });
  }

  Future<T> holding<T>(String sessionId, Future<T> Function() body) async {
    if (turnOf(sessionId) != null || !_held.add(sessionId)) {
      throw const RuntimeRefusal(
        RefusalReason.sessionBusy,
        detail: 'The session is busy.',
      );
    }
    try {
      return await body();
    } finally {
      _held.remove(sessionId);
      poke();
    }
  }

  /// Whether the history of a session is being rewritten.
  bool isHeld(String sessionId) => _held.contains(sessionId);
  Set<String> get held => {..._held};

  Future<MutationReceipt> compactNow(
    String sessionId,
    CompactSession change, {
    void Function(MutationReceipt receipt)? onCommit,
  }) {
    final session = _kernel.store.sessions.require(sessionId);
    final agent = requireAgent(_kernel, session.agentId);
    Future<MutationReceipt> compact() async {
      final lease = LeaseKeeper(_kernel);
      final cancel = _closing.child();
      try {
        return await _compactor.compactNow(
          session,
          change,
          models: modelsFor(_kernel, session, agent),
          lease: lease,
          cancel: cancel,
          onCommit: onCommit,
        );
      } on CancelledException {
        throw const RuntimeRefusal(RefusalReason.runtimeDraining);
      } finally {
        cancel.dispose();
        lease.release();
      }
    }

    return change.previewOnly ? compact() : holding(sessionId, compact);
  }
}
