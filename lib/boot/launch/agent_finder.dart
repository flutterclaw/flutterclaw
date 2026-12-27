import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show AgentSummary, Fleet, Live, MachineKind;

import '../../app/start_chat.dart';
import '../../app/state/preferences.dart';
import '../../local/this_phone.dart' show PhoneBroken, PhoneReady, PhoneState;

/// The name under which the phone knows an agent: in its share sheet, among its
/// shortcuts and in notifications.
String phoneNameOf(AgentSummary agent) => '${agent.machineId}/${agent.id}';

/// Finds the agent that somebody outside of the app means. The app may have
/// just been started for it, and knows its agents a moment later.
final class AgentFinder {
  AgentFinder({
    required this._fleet,
    required this._preferences,
    required this._phone,
  });

  final Fleet _fleet;
  final Preferences _preferences;
  final Live<PhoneState> _phone;

  /// The agent called [name], or the usual one when there is no name or nobody
  /// has it any more. Null when there is none at all, or not within [atMost].
  Future<AgentSummary?> find(
    String? name, {
    Duration atMost = const Duration(seconds: 30),
  }) async {
    final sought = name ?? _preferences.lastAgent.value;
    final found = Completer<AgentSummary?>();
    void look() {
      if (found.isCompleted) return;
      final agent = _named(sought) ?? (_isSettled ? _usual : null);
      if (agent != null || _phone.value is PhoneBroken) found.complete(agent);
    }

    final listening = <StreamSubscription<Object?>>[
      _phone.changes.listen((_) => look()),
      _fleet.machines.changes.listen((_) => look()),
      for (final machine in _fleet.machines.value)
        machine.agents.all.changes.listen((_) => look()),
    ];
    final timer = Timer(atMost, () {
      if (!found.isCompleted) found.complete(_usual);
    });
    look();
    try {
      return await found.future;
    } finally {
      timer.cancel();
      for (final subscription in listening) {
        unawaited(subscription.cancel());
      }
    }
  }

  AgentSummary? _named(String? name) {
    if (name == null) return null;
    for (final machine in _fleet.machines.value) {
      for (final agent in machine.agents.all.value) {
        if (phoneNameOf(agent) == name) return agent;
      }
    }
    return null;
  }

  AgentSummary? get _usual => usualAgentOf(_preferences, _fleet);

  /// Whether nobody new will turn up by waiting. The agents of this phone are
  /// told by its machine, a moment after they work.
  bool get _isSettled => switch (_phone.value) {
    PhoneReady() => _fleet.machines.value.any(
      (machine) =>
          machine.kind == MachineKind.phone &&
          machine.agents.all.value.isNotEmpty,
    ),
    PhoneBroken() => true,
    _ => false,
  };
}
