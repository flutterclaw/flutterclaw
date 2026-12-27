import 'dart:async';

import 'package:fc_client/fc_client.dart' show Fleet, Machine, MachineKind;
import 'package:fc_phone/fc_phone.dart' show Borrower, PhoneLoans;

import '../../host/notices/agent_faces.dart';
import '../../words/words.dart';
import '../surfaces/watching.dart';

/// Tells the loans which machines and agents there are.
final class LendingRounds {
  LendingRounds(this._loans, this._fleet);

  final PhoneLoans _loans;
  final Fleet _fleet;
  late final WatchMachines _watch;
  Set<String> _known = {};

  void start() {
    _known = _others.keys.toSet();
    _watch = WatchMachines(
      _fleet,
      of: (machine) => [machine.agents.all],
      onChange: _review,
    );
    _review();
  }

  Map<String, Machine> get _others => {
    for (final machine in _fleet.machines.value)
      if (machine.kind != MachineKind.phone) machine.id: machine,
  };

  void _review() {
    final others = _others;
    for (final gone in _known.difference(others.keys.toSet())) {
      unawaited(_loans.forget(gone));
    }
    _known = others.keys.toSet();
    for (final MapEntry(:key, :value) in others.entries) {
      final agents = {for (final agent in value.agents.all.value) agent.id};
      // An empty list is one that is not known yet.
      if (agents.isNotEmpty) _loans.setAgents(key, agents);
    }
  }

  Future<void> close() => _watch.close();
}

/// Who borrows, for what the phone itself shows meanwhile.
String nameOfBorrower(Borrower borrower, AgentFaces faces, Words words) {
  final machine =
      faces.machineName(borrower.machineId, words) ?? borrower.machineId;
  final agent = borrower.agentId;
  return agent == null
      ? machine
      : words.lendAgentOn(faces.of(borrower.machineId, agent).name, machine);
}
