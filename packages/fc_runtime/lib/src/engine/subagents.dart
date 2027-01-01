import 'dart:async';

import 'package:logging/logging.dart';

import '../api/event.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../kernel/ports.dart';
import '../kernel/refuse.dart';
import '../store/subagent_store.dart';
import '../tools/policy/surface_resolver.dart';
import 'parts.dart';
import 'subagent_report.dart';
import 'subagent_tasks.dart';
import 'subagent_time.dart';

final Logger _log = Logger('fc.engine.subagents');

/// Runs tasks for a turn in sessions of their own.
///
/// A subagent may do no more than the principal its parent works for. When it is
/// done, its result comes back to the parent session as a hidden prompt, once,
/// even if the process ends in between. It can start others in the same way and
/// is done when they are: nobody holds a place while waiting, so those below
/// always get one.
final class LocalSubagents implements SubagentRunner {
  LocalSubagents(this._kernel);

  final Kernel _kernel;
  late final SubagentTasks _tasks = SubagentTasks(_kernel);
  late final SubagentTime _time = SubagentTime(
    _kernel,
    _tasks,
    onOver: (sessionId) async {
      await stopAll(sessionId);
      _finish(sessionId);
    },
  );
  StreamSubscription<RuntimeEvent>? _events;

  /// Sessions of the subagents that are not done.
  final Set<String> _working = {};

  /// Sessions of those that are being stopped.
  final Set<String> _stopped = {};

  /// Sessions of those whose end could not be stored, or whose result could not
  /// be handed over. The next change of any session is a chance to do it.
  final Set<String> _late = {};

  /// Picks up what the last process left. Call it after the recovery of the
  /// turns, which decides what goes on.
  void start() {
    _events = _kernel.events.stream.listen(_onEvent);
    final open = _kernel.store.subagents.open;
    // First all of them: the end of one can be what another waits for.
    _working.addAll(open.map((row) => row.sessionId));
    for (final row in open) {
      if (row.status == 'running') _time.watch(row);
      _finish(row.sessionId);
    }
  }

  void close() {
    unawaited(_events?.cancel());
    _events = null;
    _time.close();
  }

  @override
  bool mayStart(String sessionId) =>
      _kernel.store.subagents.chainOf(sessionId).length <
      _kernel
          .setting<int>('delegation.max_depth', SubagentRunner.deepest)
          .clamp(1, SubagentRunner.deepest);

  @override
  Future<List<SubagentHandle>> spawn(
    List<SubagentTask> tasks,
    ToolContext context,
  ) async {
    final parentId = context.sessionId;
    if (parentId == null) {
      throw invalid('session_id', 'Subagents need a conversation.');
    }
    if (tasks.isEmpty || tasks.length > SubagentRunner.maxPerCall) {
      throw invalid(
        'tasks',
        'Give between 1 and ${SubagentRunner.maxPerCall} tasks.',
      );
    }
    if (tasks.any((task) => task.goal.trim().isEmpty)) {
      throw invalid('goal', 'A task needs a goal.');
    }
    final subagents = _kernel.store.subagents;
    if (context.principal.surface == Surface.subagent &&
            subagents.ofSession(parentId) == null ||
        !mayStart(parentId)) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail: 'This subagent cannot start others: it is too deep down.',
      );
    }
    final parent = _kernel.store.sessions.require(parentId);
    final deliver = _deliverOf(parentId);
    final rows = _kernel.store.transaction(
      () => [
        for (final task in tasks)
          task.continues == null
              ? _tasks.begin(task, context, parent, deliver)
              : _tasks.goOn(
                  _toGoOn(task.continues!, context),
                  task,
                  context,
                  parent,
                  deliver,
                ),
      ],
    );
    for (final row in rows) {
      _working.add(row.sessionId);
      final session = _kernel.store.sessions.require(row.sessionId);
      if (session.messageCount == 0) {
        _kernel.events.emit(
          (cursor) => SessionCreated(
            cursor: cursor,
            at: _kernel.now,
            agentId: session.agentId,
            sessionId: session.id,
            session: session,
          ),
        );
      }
      _announce(row);
      _kernel.turns.announce(row.sessionId);
    }
    _kernel.turns.poke();
    return [for (final row in rows) _handleOf(row)];
  }

  DeliveryTarget? _deliverOf(String sessionId) {
    for (final admission in _kernel.store.admissions.open(sessionId)) {
      if (admission.status == AdmissionStatus.started) {
        return _kernel.store.admissions.promptOf(admission.id).deliver;
      }
    }
    return null;
  }

  /// The subagent [id] that is asked to go on. It may have worked for another
  /// conversation of the same agent, as [earlier] shows them.
  SubagentRow _toGoOn(String id, ToolContext context) {
    final row = _reachable(id, context);
    if (row == null) {
      throw invalid('continue', 'There is no subagent "$id".');
    }
    if (!row.isOver ||
        _kernel.store.admissions.open(row.sessionId).isNotEmpty) {
      throw invalid('continue', 'The subagent "$id" still works.');
    }
    return row;
  }

  @override
  List<SubagentHandle> of(String sessionId) => [
    for (final row in _kernel.store.subagents.of(sessionId)) _handleOf(row),
  ];

  @override
  List<SubagentHandle> earlier(ToolContext context, {int limit = 10}) => [
    for (final row in _kernel.store.subagents.latestOf(
      context.agentId,
      limit: limit,
    ))
      if (row.isOver &&
          row.parentSessionId != context.sessionId &&
          _isOfOwner(row))
        _handleOf(row),
  ];

  @override
  bool isAwaited(String sessionId) =>
      _kernel.store.subagents.isAwaited(sessionId) ||
      _reportsTo(sessionId).isNotEmpty;

  /// The results that [sessionId] has not read to the end.
  List<Admission> _reportsTo(String sessionId) => [
    for (final admission in _kernel.store.admissions.open(sessionId))
      if (admission.submissionId.startsWith(SubagentTasks.reportPrefix))
        admission,
  ];

  SubagentHandle _handleOf(SubagentRow row) => SubagentHandle(
    id: row.id,
    sessionId: row.sessionId,
    agentId: _kernel.store.sessions.find(row.sessionId)?.agentId ?? '',
    goal: row.goal,
    status: row.status,
    text: row.result,
  );

  @override
  String? endingOf(String id) => switch (_kernel.store.subagents.find(id)) {
    final row? when row.isOver => _tasks.endingOf(row, isNews: false),
    _ => null,
  };

  /// The subagent [id], if it belongs to the conversation that asks.
  SubagentRow? _mine(String id, ToolContext context) {
    final row = _kernel.store.subagents.find(id);
    return row != null && row.parentSessionId == context.sessionId ? row : null;
  }

  SubagentRow? _reachable(String id, ToolContext context) {
    if (_mine(id, context) case final row?) return row;
    final row = _kernel.store.subagents.find(id);
    if (row == null) return null;
    final parent = _kernel.store.sessions.find(row.parentSessionId);
    return parent?.agentId == context.agentId && _isOfOwner(row) ? row : null;
  }

  /// What somebody else had a subagent do is in its conversation as its task. It
  /// must not go on with the rights of the owner.
  bool _isOfOwner(SubagentRow row) {
    final origin = originOf(_kernel, row.parentPrincipal, row.parentSessionId);
    return origin.isOwner || origin.surface == Surface.scheduled;
  }

  @override
  Future<bool> steer(String id, String text, ToolContext context) async {
    final row = _mine(id, context);
    if (row == null || row.isOver || text.trim().isEmpty) return false;
    return _kernel.turns.addNote(row.sessionId, text, by: context.principal);
  }

  @override
  Future<bool> stop(String id, ToolContext context) async {
    final row = _mine(id, context);
    if (row == null || row.isOver) return false;
    await _stop(row);
    return true;
  }

  /// Stops the subagents a turn started. The user stopped the turn and does not
  /// want to hear from them. Never throws.
  void stopAllOf(String turnId) {
    try {
      for (final row in _kernel.store.subagents.open) {
        if (row.parentTurnId != turnId || row.isOver) continue;
        unawaited(_stop(row).onError(_logFailedStop));
      }
    } on Object catch (error, stack) {
      _logFailedStop(error, stack);
    }
  }

  static void _logFailedStop(Object error, StackTrace stack) =>
      _log.severe('A subagent could not be stopped', error, stack);

  @override
  Future<void> stopAll(
    String sessionId, {
    StopReason reason = StopReason.user,
  }) async {
    for (final row in _kernel.store.subagents.of(sessionId)) {
      if (!row.isOver) await _stop(row, reason: reason);
    }
  }

  @override
  Future<bool> dropAll(String sessionId) async {
    if (!isAwaited(sessionId)) return false;
    // The results come first: while the others stop, the queue may go on and
    // somebody would read them.
    for (final row in _kernel.store.subagents.of(sessionId)) {
      if (!row.wasReported) _kernel.store.subagents.markReported(row.id);
    }
    // All at once, or the next one starts in between.
    await Future.wait([
      for (final report in _reportsTo(sessionId))
        if (report.status == AdmissionStatus.queued) _dropReport(report),
    ]);
    await stopAll(sessionId);
    return true;
  }

  Future<void> _dropReport(Admission report) async {
    try {
      await _kernel.prompts.cancel(report.id);
    } on RuntimeRefusal catch (refusal) {
      // It is being read by now.
      _log.info('A result stays: ${refusal.reason.token}');
    }
  }

  Future<void> _stop(
    SubagentRow row, {
    StopReason reason = StopReason.user,
  }) async {
    // The end of the last one below must not count as success of this one.
    _stopped.add(row.sessionId);
    try {
      // Whoever stops it knows already, so there is nothing to report.
      _kernel.store.subagents.markReported(row.id);
    } on Object catch (error, stack) {
      _log.severe('A subagent will report that it stopped', error, stack);
    }
    await stopAll(row.sessionId, reason: reason);
    try {
      for (final admission in _kernel.store.admissions.open(row.sessionId)) {
        if (admission.status == AdmissionStatus.queued) {
          await _kernel.prompts.cancel(admission.id);
        }
      }
      await _kernel.prompts.interrupt(
        row.sessionId,
        holdQueue: false,
        reason: reason,
      );
    } on RuntimeRefusal catch (refusal) {
      // It started between the look and the attempt, and is interrupted next.
      _log.info('Stopping a subagent: ${refusal.reason.token}');
      await _kernel.prompts.interrupt(
        row.sessionId,
        holdQueue: false,
        reason: reason,
      );
    }
    // Without a turn, because it waited for others, nothing else ends it.
    _finish(row.sessionId);
  }

  void _onEvent(RuntimeEvent event) {
    final sessionId = event.sessionId;
    if (sessionId == null) return;
    if (event is SessionStateChanged && _late.isNotEmpty) {
      final late = {..._late};
      _late.clear();
      late.forEach(_finish);
    }
    if (!_working.contains(sessionId)) return;
    switch (event) {
      case TurnStarted():
        _markRunning(sessionId);
      case SessionStateChanged():
        // The session is idle: every prompt was answered or cancelled.
        if (event.pending.isEmpty) _finish(sessionId);
      default:
    }
  }

  void _markRunning(String sessionId) {
    final subagents = _kernel.store.subagents;
    try {
      final row = subagents.ofSession(sessionId);
      if (row == null) return;
      _time.watch(row);
      if (row.status != 'queued') return;
      subagents.setStatus(row.id, 'running');
      _announce(subagents.find(row.id)!);
    } on Object catch (error, stack) {
      // It shows as queued until it is done.
      _log.severe('The state of a subagent could not be stored', error, stack);
    }
  }

  void _finish(String sessionId) {
    try {
      _check(sessionId);
    } on Object catch (error, stack) {
      _log.severe('The end of a subagent could not be stored', error, stack);
      _late.add(sessionId);
    }
  }

  /// Closes a subagent whose session has nothing left to do and waits for no
  /// others, and hands over what it found.
  void _check(String sessionId) {
    final store = _kernel.store;
    final row = store.subagents.ofSession(sessionId);
    if (row == null) {
      _forget(sessionId); // Deleted with its parent.
      return;
    }
    if (row.isOver) return unawaited(_report(row));
    if (store.admissions.open(sessionId).isNotEmpty ||
        store.subagents.isAwaited(sessionId)) {
      return;
    }
    store.subagents.setStatus(row.id, switch (store.admissions.lastOutcomeOf(
      sessionId,
    )) {
      _ when _stopped.contains(sessionId) => 'interrupted',
      AdmissionOutcome.completed => 'completed',
      AdmissionOutcome.failed => 'failed',
      _ => 'interrupted',
    }, result: _tasks.resultOf(row));
    final done = store.subagents.find(row.id)!;
    _announce(done);
    unawaited(_report(done));
  }

  void _forget(String sessionId) {
    _working.remove(sessionId);
    _stopped.remove(sessionId);
    _time.forget(sessionId);
  }

  void _announce(SubagentRow row) {
    final session = _kernel.store.sessions.find(row.parentSessionId);
    if (session == null) return;
    _kernel.events.emit(
      (cursor) => SubagentChanged(
        cursor: cursor,
        at: _kernel.now,
        agentId: session.agentId,
        sessionId: row.parentSessionId,
        subagentId: row.id,
        goal: row.goal,
        status: row.status,
        childSessionId: row.sessionId,
        text: row.isOver ? row.result : null,
      ),
    );
  }

  Future<void> _report(SubagentRow row) async {
    _forget(row.sessionId);
    if (!row.wasReported) await _handOver(row);
    // A subagent that waited only for this one is done as well, unless it has
    // a report to read now.
    if (_working.contains(row.parentSessionId)) _finish(row.parentSessionId);
  }

  /// Hands the result to the parent session. The submission id makes a second
  /// attempt harmless.
  Future<void> _handOver(SubagentRow row) async {
    try {
      await _kernel.prompts.submit(
        PromptSubmission(
          sessionId: row.parentSessionId,
          submissionId: _tasks.reportIdOf(row),
          text: reportOf(
            row,
            deadline: _tasks.deadlineOf(row),
            ending: _tasks.endingOf(row, isNews: true),
            now: _kernel.now,
            othersWork: _kernel.store.subagents
                .of(row.parentSessionId)
                .any((other) => !other.isOver),
          ),
          isHidden: true,
          deliver: row.deliver,
        ),
        by: row.parentPrincipal,
      );
      if (_kernel.phase != RuntimePhase.stopped) {
        _kernel.store.subagents.markReported(row.id);
      }
    } on RuntimeRefusal catch (refusal) {
      if (refusal.reason == RefusalReason.runtimeDraining) return;
      // It was handed over before the process ended, in words that depend on
      // the moment, or the agent is gone. Neither changes.
      if (refusal.reason != RefusalReason.admissionConflict) {
        _log.warning(
          'Nobody takes the result of a subagent: ${refusal.reason.token}',
        );
      }
      _kernel.store.subagents.markReported(row.id);
    } on Object catch (error, stack) {
      _log.severe('The result of a subagent is not handed over', error, stack);
      _late.add(row.sessionId);
    }
  }
}
