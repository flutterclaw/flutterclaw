import 'dart:async';

import 'package:fc_client/fc_client.dart';

import '../../../local/this_phone.dart'
    show AgentProfile, PhoneAgents, VoiceCalls;
import '../chat_acts.dart';

enum FirstStep {
  /// The user has the first word, as in every other chat.
  none,

  /// They choose between writing and a call.
  choosing,

  /// The agent is about to speak.
  beginning,
}

/// Lets an agent of this phone that has not met its user speak first, in an
/// empty chat somebody looks at.
final class FirstWords {
  FirstWords({
    required this._agents,
    required this._calls,
    required this._acts,
    required this._onBegun,
  }) {
    if (_acts.machine.kind != MachineKind.phone) return;
    // Nothing is offered for a moment and then taken away.
    if (_isDue) _step.value = FirstStep.beginning;
    _changes = _agents.all.changes.listen((_) => _look());
    _acts.isLookedAt.addListener(_look);
    _look();
  }

  final PhoneAgents _agents;
  final VoiceCalls _calls;
  final ChatActs _acts;

  /// The agent speaks in the chat with this id.
  final void Function(String chatId) _onBegun;

  final LiveValue<FirstStep> _step = LiveValue(FirstStep.none);
  StreamSubscription<Object?>? _changes;

  /// Once is enough for a chat: whoever sees it is not surprised later.
  bool _hasLooked = false;
  bool _isClosed = false;

  Live<FirstStep> get step => _step;

  AgentProfile? get _agent => _agents.all.value
      .where((agent) => agent.id == _acts.handle.details.value.agent.id)
      .firstOrNull;

  /// Somebody who has something to say already does not wait for a greeting.
  bool get _isDue => (_agent?.isNew ?? false) && _acts.desk.message.isEmpty;

  void _look() {
    if (_step.value == FirstStep.choosing && !(_agent?.isNew ?? false)) {
      // They have met elsewhere, such as in the call.
      _step.value = FirstStep.none;
    }
    if (_hasLooked || !_acts.isLookedAt.value || _agent == null) return;
    _hasLooked = true;
    if (!_isDue) {
      _step.value = FirstStep.none;
      return;
    }
    _step.value = FirstStep.beginning;
    unawaited(_choose());
  }

  Future<void> _choose() async {
    var canCall = false;
    try {
      canCall = await _calls.canCall(agentId: _agent!.id);
    } on Trouble {
      // Writing is always possible.
    }
    if (_isClosed) return;
    if (canCall) {
      _step.value = FirstStep.choosing;
      return;
    }
    await begin();
  }

  /// The agent writes.
  Future<void> begin() async {
    final agent = _agent;
    if (agent == null) return;
    _step.value = FirstStep.beginning;
    String? chatId;
    try {
      chatId = await _agents.beginFirstConversation(agent.id);
    } on Trouble {
      // The chat is there all the same, and the user can begin.
    }
    if (_isClosed) return;
    chatId == null ? _step.value = FirstStep.none : _onBegun(chatId);
  }

  void close() {
    _isClosed = true;
    unawaited(_changes?.cancel());
    _acts.isLookedAt.removeListener(_look);
    _step.close();
  }
}
