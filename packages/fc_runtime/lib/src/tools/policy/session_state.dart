import 'dart:collection';

import '../../kernel/kernel.dart';
import '../../store/message_store.dart' show HistoryRow;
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

  void markUntrusted(String? turnId) => _untrustedTurn = turnId ?? '';

  bool isGranted(String tool, String scope) =>
      _grants.contains('$tool\u0000$scope');

  void grant(String tool, String scope) => _grants.add('$tool\u0000$scope');

  /// What was allowed for one turn, and which.
  final Set<String> _ofTurn = {};
  String? _grantedTurn;

  bool isGrantedFor(String? turnId, String tool, String scope) =>
      turnId != null &&
      turnId == _grantedTurn &&
      _ofTurn.contains('$tool\u0000$scope');

  void grantFor(String? turnId, String tool, String scope) {
    if (turnId != _grantedTurn) _ofTurn.clear();
    _grantedTurn = turnId;
    _ofTurn.add('$tool\u0000$scope');
  }

  /// Tools that were not to be set up, and in which turn.
  final Set<String> _refused = {};
  String? _refusedTurn;

  bool isRefusedIn(String? turnId, String tool) =>
      turnId != null && turnId == _refusedTurn && _refused.contains(tool);

  void refuseIn(String? turnId, String tool) {
    if (turnId != _refusedTurn) _refused.clear();
    _refusedTurn = turnId;
    _refused.add(tool);
  }
}

/// Whether the transcript of [sessionId] has text of a stranger that the model
/// still sees.
bool showsUntrustedText(Kernel kernel, String sessionId) =>
    kernel.store.messages.showsText(sessionId, marker: untrustedOpening);

/// Whether what [sessionId] was told of earlier runs of its routine can have the
/// words of a stranger in it.
bool showsSecondHandText(Kernel kernel, String sessionId) =>
    kernel.store.messages.showsText(sessionId, marker: secondHandOpening);

/// Whether something of a stranger can be behind what is said in [sessionId]: it
/// stands there itself, or one of its subagents has read it.
bool hasReadStrangers(Kernel kernel, String sessionId) =>
    showsUntrustedText(kernel, sessionId) ||
    showsSecondHandText(kernel, sessionId) ||
    kernel.store.subagents
        .below(sessionId)
        .any((child) => showsUntrustedText(kernel, child.sessionId));

/// The states by session id. The least recently used ones are dropped, which
/// makes the agent ask again and read files again.
///
/// Whether text of strangers was seen must not be forgotten, neither then nor
/// when the process ends in the middle of a turn, because it is what makes the
/// agent ask. The transcript tells it, where such text is always wrapped: the
/// results of tools, and what the model reads of a message besides its text.
final class ToolSessionStates {
  ToolSessionStates(this._kernel);

  static const int _limit = 200;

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
        .any(_isWrapped);
    if (isFound) state.markUntrusted(turnId);
    return isFound;
  }

  /// Whether text of a stranger is in what the model sees of [sessionId], from
  /// any turn.
  bool sawUntrustedText(String sessionId) {
    final state = of(sessionId);
    if (state._untrustedTurn != null) return true;
    final isFound = showsUntrustedText(_kernel, sessionId);
    if (isFound) state.markUntrusted(null);
    return isFound;
  }

  /// A message of a person carries it in what was added for the model, such as
  /// the message they answer.
  static bool _isWrapped(HistoryRow row) => switch (row.message.role) {
    'tool' => row.message.text.contains(untrustedOpening),
    'user' => row.apiText?.contains(untrustedOpening) ?? false,
    _ => false,
  };

  void forget(String sessionId) => _states.remove(sessionId);
}
