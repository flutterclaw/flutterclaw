import 'dart:collection';

import '../files/file_ledger.dart';
import '../pipeline/loop_guard.dart';

/// What the tools remember of one session until the process ends.
final class ToolSessionState {
  final Set<String> _grants = {};
  final FileLedger files = FileLedger();
  final LoopGuard guard = LoopGuard();

  /// Skills whose text the model has seen, which it needs before changing them.
  final Set<String> viewedSkills = {};

  String? _untrustedTurn;

  /// Whether untrusted text was ever returned in this session.
  bool get sawUntrustedText => _untrustedTurn != null;

  /// Whether untrusted text entered the turn [turnId].
  bool isUntrusted(String? turnId) => _untrustedTurn == (turnId ?? '');

  void markUntrusted(String? turnId) => _untrustedTurn = turnId ?? '';

  bool isGranted(String tool, String scope) =>
      _grants.contains('$tool\u0000$scope');

  void grant(String tool, String scope) => _grants.add('$tool\u0000$scope');
}

/// The states by session id. The least recently used ones are dropped, which
/// at worst makes the agent ask again.
final class ToolSessionStates {
  static const int _limit = 200;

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

  ToolSessionState? peek(String? sessionId) => _states[sessionId];

  void forget(String sessionId) => _states.remove(sessionId);
}
