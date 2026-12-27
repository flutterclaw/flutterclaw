import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/event.dart';
import '../api/host.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import 'compaction_plan.dart' show cutBefore;
import 'compactor.dart';
import 'feed.dart';
import 'lease_keeper.dart';
import 'notices.dart';
import 'parts.dart';
import 'texts.dart';
import 'titles.dart';
import 'turn.dart';
import 'turn_end.dart';
import 'turn_runner.dart';
import 'turn_trace.dart';
import 'user_message.dart';

final Logger _log = Logger('fc.engine.scheduler');

/// A session that has a slot: its turn runs or is about to start.
final class TurnSlot {
  TurnSlot(this.sessionId, {required this.isSubagent});

  final String sessionId;
  final bool isSubagent;
  final CancelToken cancel = CancelToken();
  StopReason? stopReason;

  /// Stop was pressed before the turn began, with prompts waiting behind it.
  bool holdsQueue = false;

  /// Null until the prompt is claimed.
  Turn? turn;

  /// Completes when the slot is free again.
  late final Future<void> done;

  void stop(StopReason reason) {
    stopReason ??= reason;
    turn?.stopReason ??= reason;
    cancel.cancel(describeStop(reason));
  }
}

/// Decides which prompts run now, and runs them.
final class Scheduler {
  Scheduler(this._kernel);

  final Kernel _kernel;
  late final Compactor _compactor = Compactor(_kernel);
  late final Titles _titles = Titles(_kernel);

  final Map<String, TurnSlot> _slots = {};

  /// Sessions whose history is being rewritten.
  final Set<String> _held = {};

  /// Sessions whose prompt could not be started because of an error. They wait
  /// for the next prompt instead of failing in a loop.
  final Set<String> _stuck = {};

  /// Turns that ended while the store could not be written.
  final Map<String, AdmissionOutcome> _unsettled = {};
  final Set<Future<void>> _errands = {};
  final CancelToken _closing = CancelToken();
  StreamSubscription<DeviceStatus>? _status;

  /// The running turn of a session, if it has not ended.
  Turn? turnOf(String sessionId) => switch (_slots[sessionId]?.turn) {
    final turn? when !turn.isOver => turn,
    _ => null,
  };

  TurnSlot? slotOf(String sessionId) => _slots[sessionId];

  void start() {
    _kernel.phase = RuntimePhase.ready;
    _status = _kernel.host.statusChanges.listen((_) => poke());
    poke();
  }

  /// Waits for the running turns, stops those that take longer than [grace] and
  /// starts nothing new.
  Future<void> stop(Duration grace) async {
    _kernel.phase = RuntimePhase.draining;
    unawaited(_status?.cancel());
    if (_slots.isNotEmpty && grace > Duration.zero) {
      final isOver = Completer<void>();
      final limit = Timer(grace, isOver.complete);
      await Future.any([
        isOver.future,
        Future.wait([for (final slot in _slots.values) slot.done]),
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
    _kernel.phase = RuntimePhase.stopped;
  }

  /// Sessions that may run at the same time.
  int get _limit {
    final status = _kernel.host.status;
    final isLow = (status.batteryPercent ?? 100) < 20;
    return status.isLowPowerMode || (isLow && !(status.isCharging ?? false))
        ? 2
        : 3;
  }

  /// One slot always stays free of subagents, so that the user is not kept
  /// waiting by work they handed out.
  int get _subagentLimit => _kernel
      .setting<int>('delegation.max_concurrent_children', 2)
      .clamp(1, _limit - 1);

  /// Whether the phone is in no state for work nobody waits for.
  bool get _isExhausted {
    final status = _kernel.host.status;
    return status.thermal == ThermalLevel.critical ||
        ((status.batteryPercent ?? 100) < 5 && !(status.isCharging ?? false));
  }

  /// Starts as many turns as there are free slots.
  void poke() {
    if (_kernel.phase != RuntimePhase.ready) return;
    _settleLeftovers();
    if (_slots.length >= _limit) return;
    for (final id in _kernel.store.admissions.runnableSessions()) {
      if (_slots.length >= _limit) return;
      if (_slots.containsKey(id) || _held.contains(id) || _stuck.contains(id)) {
        continue;
      }
      final source = _kernel.store.sessions.require(id).source;
      final isSubagent = source == SessionSource.subagent;
      if (_isExhausted && (isSubagent || source == SessionSource.cron)) {
        continue;
      }
      if (isSubagent &&
          _slots.values.where((slot) => slot.isSubagent).length >=
              _subagentLimit) {
        continue;
      }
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
      if (_held.contains(slot.sessionId)) return;
      final openCalls = _claim(slot, lease);
      final turn = slot.turn;
      if (turn == null) return;
      final end = _kernel.events.turnOf(turn.admissionId)..ignore();
      _announceStart(turn);
      await TurnRunner(turn, _compactor).run(openCalls: openCalls);
      _afterwards(turn, await end);
    } on Object catch (error, stack) {
      _log.severe('A prompt could not be started', error, stack);
      _stuck.add(slot.sessionId);
    } finally {
      await lease.release();
    }
  }

  /// Marks the prompt as started and stores the user's message, both or
  /// neither. Returns the calls an earlier process left open.
  List<ToolCallPart> _claim(TurnSlot slot, LeaseKeeper lease) {
    final store = _kernel.store;
    return store.transaction(() {
      final claim = store.admissions.claimNext(
        slot.sessionId,
        epoch: _kernel.identity.authorityEpoch,
        turnId: _kernel.randomId(),
        now: _kernel.now,
      );
      if (claim == null) return const [];
      final session = store.sessions.require(slot.sessionId);
      final agent =
          _kernel.agents.find(session.agentId) ?? _kernel.agents.defaultAgent;
      final trace = claim.isResume
          ? TurnTrace(store.messages.ofTurn(session.id, claim.turnId))
          : null;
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
      if (slot.holdsQueue) holdQueue(session.id);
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
      if (trace != null) {
        if (_hasLaterPrompt(session.id, messageId)) {
          turn.appendNudge(Nudge.returnTo(cutBefore(claim.prompt.text, 500)));
        }
        turn
          ..modelCalls = trace.modelCalls
          ..shown = trace.shown
          ..shownReasoning = trace.shownReasoning
          ..fragmentId = trace.fragmentId
          ..fragmentText = trace.fragmentText;
      }
      lease.onChange = ({required isSuspended}) {
        store.admissions.setSuspended(
          claim.admission.id,
          suspended: isSuspended,
        );
        isSuspended
            ? feed.status('suspended', 'Waiting until the app may go on')
            : feed.clearWaiting();
      };
      slot.turn = turn;
      return trace?.openCalls ?? const [];
    });
  }

  bool _hasLaterPrompt(String sessionId, int messageId) => _kernel
      .store
      .messages
      .history(sessionId)
      .any(
        (row) =>
            row.message.id > messageId &&
            row.message.role == 'user' &&
            row.message.submissionId != null,
      );

  void _announceStart(Turn turn) {
    announce(turn.sessionId);
    turn.feed.started(userMessageId: turn.userMessageId);
    // A client that saw nothing of the earlier process gets what it had shown.
    turn.feed
      ..text(turn.shown)
      ..reasoning(turn.shownReasoning);
  }

  void _afterwards(Turn turn, TurnCompleted end) {
    turn.lease.onChange = null;
    final stored = _kernel.store.admissions.find(turn.admissionId);
    if (stored?.status == AdmissionStatus.started) {
      _unsettled[turn.admissionId] = switch (end.status) {
        TurnStatus.interrupted => AdmissionOutcome.interrupted,
        _ => AdmissionOutcome.failed,
      };
    }
    noticeTurnEnd(_kernel, turn.claim, end);
    if (end.status == TurnStatus.complete) {
      late final Future<void> errand;
      errand = _titles
          .name(turn.sessionId, turn.models)
          .whenComplete(() => _errands.remove(errand));
      _errands.add(errand);
    }
  }

  void _settleLeftovers() {
    if (_unsettled.isEmpty) return;
    try {
      for (final MapEntry(:key, :value) in {..._unsettled}.entries) {
        _kernel.store.admissions.settle(key, value, now: _kernel.now);
        _unsettled.remove(key);
      }
    } on Object catch (error, stack) {
      _log.severe('The store still cannot be written', error, stack);
    }
  }

  /// Makes the prompts behind a stopped turn wait. Does nothing without any.
  void holdQueue(String sessionId) {
    final store = _kernel.store;
    final hasMore = store.admissions
        .open(sessionId)
        .any((admission) => admission.status == AdmissionStatus.queued);
    if (hasMore) store.sessions.update(sessionId, {'queue_held': 1});
  }

  void announce(String sessionId) {
    final store = _kernel.store;
    final session = store.sessions.find(sessionId);
    if (session == null) return;
    _kernel.events.emit(
      (cursor) => SessionStateChanged(
        cursor: cursor,
        at: _kernel.now,
        agentId: session.agentId,
        sessionId: sessionId,
        // Read when it is delivered, so that it is never older than a snapshot
        // that was taken before it.
        session: store.sessions.find(sessionId) ?? session,
        pending: store.admissions.open(sessionId),
        queueHeld:
            store.sessions.find(sessionId) != null &&
            store.sessions.frame(sessionId).queueHeld,
      ),
    );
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

  Future<MutationReceipt> compactNow(
    String sessionId,
    CompactSession change, {
    void Function(MutationReceipt receipt)? onCommit,
  }) {
    final session = _kernel.store.sessions.require(sessionId);
    final agent =
        _kernel.agents.find(session.agentId) ?? _kernel.agents.defaultAgent;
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
        await lease.release();
      }
    }

    return change.previewOnly ? compact() : holding(sessionId, compact);
  }
}
