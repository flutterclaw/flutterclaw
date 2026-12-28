import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show AgentSummary, Fleet, Live, MachineKind;

import '../../app/start_chat.dart';
import '../../app/state/preferences.dart';
import '../../local/this_phone.dart' show PhoneBroken, PhoneReady, PhoneState;
import '../surfaces/watching.dart';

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

  /// The agent that [find] would find without waiting.
  AgentSummary? findNow(String? name) =>
      _named(name ?? _preferences.lastAgent.value) ??
      (_isSettled ? _usual : null);

  /// The agent called [name], or the usual one when there is no name or nobody
  /// has it any more. Null when there is none at all, or not within [atMost].
  Future<AgentSummary?> find(
    String? name, {
    Duration atMost = const Duration(seconds: 30),
  }) async {
    final late = Completer<void>();
    final timer = Timer(atMost, late.complete);
    try {
      await _until(
        () => findNow(name) != null || _phone.value is PhoneBroken,
        orElse: late.future,
      );
    } finally {
      timer.cancel();
    }
    return findNow(name) ?? _usual;
  }

  /// Completes when there is any agent, or with [end].
  Future<void> any(Future<void> end) =>
      _until(() => _usual != null, orElse: end);

  Future<void> _until(
    bool Function() isSo, {
    required Future<void> orElse,
  }) async {
    final done = Completer<void>();
    void look() {
      if (!done.isCompleted && isSo()) done.complete();
    }

    final machines = WatchMachines(
      _fleet,
      of: (machine) => [machine.agents.all],
      onChange: look,
    );
    final phone = _phone.changes.listen((_) => look());
    look();
    try {
      await Future.any([done.future, orElse]);
    } finally {
      unawaited(phone.cancel());
      unawaited(machines.close());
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
