import 'dart:convert';

import '../kernel/kernel.dart';
import '../store/subagent_store.dart';

/// Counts how often in a row an agent gave work away that failed, while nobody
/// wrote to it.
///
/// Each result wakes the agent for a turn of its own, so an agent that answers
/// every failure by another attempt would go on without end: the limit of steps
/// counts for one turn. The count is kept with the session, where the end of the
/// process does not set it back.
final class FailedHelpers {
  const FailedHelpers(this._kernel);

  /// After so many the agent has to say what is wrong.
  static const int most = 3;

  static const String _key = 'failed_helpers';

  final Kernel _kernel;

  bool areTooMany(String sessionId) => _turnsOf(sessionId).length >= most;

  /// Takes the end of [row] into account. Several of one turn that fail count
  /// once, and so does the same one a second time. One that somebody stopped
  /// says nothing.
  void note(SubagentRow row) {
    final sessionId = row.parentSessionId;
    switch (row.status) {
      case 'completed':
        forget(sessionId);
      case 'failed':
        final turns = _turnsOf(sessionId);
        final turn = row.parentTurnId ?? row.id;
        if (turns.length < most && !turns.contains(turn)) {
          _store(sessionId, [...turns, turn]);
        }
    }
  }

  /// Somebody wrote, so the agent may try again.
  void forget(String sessionId) {
    if (_turnsOf(sessionId).isNotEmpty) _store(sessionId, null);
  }

  List<Object?> _turnsOf(String sessionId) =>
      switch (_kernel.store.sessions.frame(sessionId).options[_key]) {
        final List<Object?> turns => turns,
        _ => const [],
      };

  void _store(String sessionId, List<Object?>? turns) {
    final sessions = _kernel.store.sessions;
    final options = {...sessions.frame(sessionId).options, _key: turns}
      ..removeWhere((_, value) => value == null);
    // Nobody who edits the chat has to know.
    sessions.update(sessionId, {'options': jsonEncode(options)}, bump: false);
  }
}
