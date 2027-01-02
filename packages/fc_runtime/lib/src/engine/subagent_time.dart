import 'dart:async';

import 'package:logging/logging.dart';

import '../api/prompt.dart';
import '../kernel/kernel.dart';
import '../store/subagent_store.dart';
import 'parts.dart';
import 'subagent_tasks.dart';

final Logger _log = Logger('fc.engine.subagents');

/// Ends subagents whose time is over. There is a timer only for one that works
/// and has a limit.
final class SubagentTime {
  SubagentTime(this._kernel, this._tasks, {required this._onOver});

  /// For the last answer, which says what there is.
  static const Duration _grace = Duration(minutes: 1);

  final Kernel _kernel;
  final SubagentTasks _tasks;

  /// Stops what a subagent waits for, and ends it if no turn of it runs.
  final Future<void> Function(String sessionId) _onOver;
  final Map<String, Timer> _timers = {};

  /// Call it whenever a turn of a subagent begins: the task may have several,
  /// also in different processes, and its time goes on in between.
  void watch(SubagentRow row) {
    _tasks.resumeTime(row);
    final deadline = _tasks.deadlineOf(row);
    if (deadline == null) return;
    final rest = deadline.difference(_kernel.now);
    if (rest <= Duration.zero) return _end(row.sessionId);
    _timers[row.sessionId]?.cancel();
    _timers[row.sessionId] = Timer(rest, () => _end(row.sessionId));
  }

  void _end(String sessionId) {
    _timers.remove(sessionId)?.cancel();
    if (_kernel.turns.isRunning(sessionId)) {
      _kernel.turns.endTime(sessionId);
      _timers[sessionId] = Timer(_grace, () => _cut(sessionId));
    }
    unawaited(_onOver(sessionId).onError(_logFailure));
  }

  void _cut(String sessionId) {
    _timers.remove(sessionId);
    unawaited(
      _kernel.prompts
          .interrupt(sessionId, holdQueue: false, reason: StopReason.timeLimit)
          .onError(_logFailure),
    );
  }

  static void _logFailure(Object error, StackTrace stack) =>
      _log.severe('A subagent could not be ended in time', error, stack);

  /// Stops its clock until [watch].
  void pause(SubagentRow row) {
    forget(row.sessionId);
    _tasks.pauseTime(row);
  }

  void forget(String sessionId) => _timers.remove(sessionId)?.cancel();

  void close() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }
}
