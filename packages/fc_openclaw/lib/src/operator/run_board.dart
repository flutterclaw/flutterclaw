import '../models/chat_message.dart';
import '../models/run_event.dart';
import 'chat_update.dart';
import 'run_state.dart';

/// The runs of one chat, built from the events of the gateway.
final class RunBoard {
  RunBoard(this._report);

  /// Finished runs to remember. Their last events arrive within seconds.
  static const _maxFinished = 100;

  final void Function(ChatUpdate update) _report;
  final Map<String, RunState> _runs = {};

  /// Runs that are over, oldest first. Late events of theirs must not bring
  /// them back.
  final Set<String> _finished = {};

  /// The runs that go on right now.
  Iterable<RunState> get runs => _runs.values;

  /// The gateway has accepted a message, which starts [runId].
  void started(String runId, int epoch) {
    if (_finished.contains(runId)) return;
    final isNew = !_runs.containsKey(runId);
    final run = _run(runId, epoch);
    if (isNew) _report(ChatRunStatus(run));
  }

  void onChat(ChatEvent event, int epoch) {
    final id = event.scope.runId;
    if (_finished.contains(id)) return;
    final run = _run(id, epoch);
    switch (event) {
      case ChatStatus(:final phase):
        run.enter(phase);
        _report(ChatRunStatus(run));
      case ChatDelta():
        final appended = run.addDelta(event);
        if (appended != '') _report(ChatRunText(run, appended: appended));
      case ChatSideResult(:final question, :final text):
        run.answerAside(question, text);
        _report(ChatRunText(run, appended: null));
      case ChatEnded(isAborted: true, :final message):
        _finish(run, RunAborted(message: message));
      case ChatEnded(:final message, :final stopReason):
        _finish(run, RunCompleted(message: message, stopReason: stopReason));
      case ChatFailed(:final failure):
        _finish(run, RunFailed(failure));
    }
  }

  void onAgent(AgentEvent event, int epoch) {
    final id = event.scope.runId;
    if (_finished.contains(id)) return;
    // A run that ended before this chat was opened still reports its last
    // stages. Those must not make it look alive.
    if (event is AgentLifecycle &&
        !event.isWaitingForApproval &&
        !_runs.containsKey(id)) {
      return;
    }
    final run = _run(id, epoch);
    if (_apply(event, run) case final update?) _report(update);
  }

  /// Takes the runs of earlier connections off the board and returns them.
  /// They ended unseen, except for [running], the one the gateway still knows.
  ///
  /// They may be revived: a gateway that restarts can take up a run again.
  List<RunState> settle(int epoch, {required InFlightRun? running}) {
    final settled = [
      for (final run in _runs.values)
        if (run.lastEpoch < epoch && run.runId != running?.runId) run,
    ];
    for (final run in settled) {
      _runs.remove(run.runId);
      run.end(const RunSettledUnseen());
    }
    return settled;
  }

  /// Takes up a run in the middle, with all it has done so far. See
  /// [RunState.startFrom].
  void resume(InFlightRun snapshot, int epoch, {String? delivered}) {
    if (_finished.contains(snapshot.runId)) return;
    final run = _run(snapshot.runId, epoch)
      ..startFrom(snapshot, epoch, delivered: delivered);
    _report(ChatRunText(run, appended: null));
    for (final event in snapshot.events) {
      _apply(event, run);
    }
    if (run.thinking.isNotEmpty) _report(ChatRunThinking(run, appended: null));
    for (final tool in run.tools) {
      _report(ChatRunTool(run, tool));
    }
    _report(ChatRunStatus(run));
  }

  /// Returns the update that [event] causes, or null if it changes nothing.
  static ChatUpdate? _apply(AgentEvent event, RunState run) {
    switch (event) {
      case AgentThinking():
        final appended = run.addThinking(event);
        return appended == '' ? null : ChatRunThinking(run, appended: appended);
      case AgentTool():
        return ChatRunTool(run, run.addTool(event));
      case AgentStatus(:final phase, :final message, :final retryAt):
        // The chat event has already reported a stage without details.
        if (run.phase == phase && message == null && retryAt == null) {
          return null;
        }
        run.enter(phase, message: message, retryAt: retryAt);
      case AgentLifecycle(isWaitingForApproval: true, :final approvalId):
        run.waitingForApprovalId = approvalId;
      case AgentLifecycle(isApprovalResolved: true):
        run.waitingForApprovalId = null;
      case AgentLifecycle():
        return null;
    }
    return ChatRunStatus(run);
  }

  RunState _run(String id, int epoch) =>
      (_runs[id] ??= RunState(id))..lastEpoch = epoch;

  void _finish(RunState run, RunOutcome outcome) {
    run.end(outcome);
    _runs.remove(run.runId);
    _finished.add(run.runId);
    if (_finished.length > _maxFinished) _finished.remove(_finished.first);
    _report(ChatRunEnded(run));
  }
}
