import 'dart:collection';

import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../files/file_ledger.dart';
import '../pipeline/loop_guard.dart';
import '../pipeline/untrusted.dart';

/// What the tools remember of one session until the process ends.
final class ToolSessionState {
  final Set<String> _grants = {};
  final FileLedger files = FileLedger();
  final LoopGuard guard = LoopGuard();

  /// Skills whose text the model has seen, which it needs before changing them.
  final Set<String> viewedSkills = {};

  /// The last turn that got text from a stranger.
  String? _untrustedTurn;

  /// The last turn whose stored messages were looked at.
  String? _checkedTurn;
  bool _isHistoryChecked = false;

  void markUntrusted(String? turnId) => _untrustedTurn = turnId ?? '';

  bool isGranted(String tool, String scope) =>
      _grants.contains('$tool\u0000$scope');

  void grant(String tool, String scope) => _grants.add('$tool\u0000$scope');
}

/// The states by session id. The least recently used ones are dropped, which
/// makes the agent ask again and read files again.
///
/// Whether text of strangers was seen must not be forgotten, neither then nor
/// when the process ends in the middle of a turn, because it is what makes the
/// agent ask. The transcript tells it, where such text is always wrapped.
final class ToolSessionStates {
  ToolSessionStates(this._kernel);

  static const int _limit = 200;

  /// Messages of a session that are searched for wrapped text.
  static const int _searched = 2000;

  final Kernel _kernel;
  final LinkedHashMap<String, ToolSessionState> _states = LinkedHashMap();

  /// The state of [sessionId]; a fresh one that is not kept when there is no
  /// session.
  ToolSessionState of(String? sessionId) {
    if (sessionId == null) return ToolSessionState();
    final state = _states.remove(sessionId) ?? ToolSessionState();
    _states[sessionId] = state;
    if (_states.length > _limit) _states.remove(_states.keys.first);
    return state;
  }

  /// Whether text of a stranger entered the turn [turnId] of [sessionId].
  bool isUntrusted(String? sessionId, String? turnId) {
    if (sessionId == null) return false;
    final state = of(sessionId);
    if (state._untrustedTurn == (turnId ?? '')) return true;
    if (turnId == null || state._checkedTurn == turnId) return false;
    state._checkedTurn = turnId;
    final isFound = _kernel.store.messages
        .ofTurn(sessionId, turnId)
        .any((row) => _isWrapped(row.message));
    if (isFound) state.markUntrusted(turnId);
    return isFound;
  }

  /// Whether text of a stranger was ever returned in [sessionId].
  bool sawUntrustedText(String sessionId) {
    final state = of(sessionId);
    if (state._untrustedTurn != null) return true;
    if (state._isHistoryChecked) return false;
    state._isHistoryChecked = true;
    final isFound = _kernel.store.messages
        .page(sessionId, const MessageQuery(limit: _searched))
        .messages
        .any(_isWrapped);
    if (isFound) state.markUntrusted(null);
    return isFound;
  }

  static bool _isWrapped(MessageRecord message) =>
      message.role == 'tool' && message.text.contains(untrustedOpening);

  void forget(String sessionId) => _states.remove(sessionId);
}
