import 'dart:ui' show Brightness, Color;

import 'package:fc_client/fc_client.dart' show Fleet, Live, MachineKind;
import 'package:fc_design/fc_design.dart' show AgentHue;
import 'package:fc_native/fc_native.dart' show NoticeAgent, NoticeTint;
import 'package:flutter/foundation.dart' show immutable;

import '../../app/agent_look.dart' show hueIn, hueSetting;
import '../../app/look/machines.dart';
import '../../app/state/preferences.dart';
import '../../local/this_phone.dart' show AgentProfile;
import '../../words/words.dart';

/// Name and color of an agent as the system shows them.
@immutable
final class AgentFace {
  const AgentFace({required this.id, required this.name, required this.hue});

  final String id;
  final String name;
  final AgentHue hue;

  NoticeAgent get agent => NoticeAgent(
    id: id,
    name: name,
    orbColors: orb,
    color: hue.colors(Brightness.light).solid.toARGB32(),
  );

  /// The phone paints it: iOS ends an app whose Dart paints while it is not on
  /// the screen.
  List<int> get orb => [
    for (final Color color in hue.colors(Brightness.light).orb)
      color.toARGB32(),
  ];

  NoticeTint get tint => NoticeTint(
    light: hue.colors(Brightness.light).solid.toARGB32(),
    dark: hue.colors(Brightness.dark).solid.toARGB32(),
  );
}

/// Finds out how agents look, the same way the screens do.
final class AgentFaces {
  AgentFaces(this._preferences);

  final Preferences _preferences;
  Fleet? _fleet;
  Live<List<AgentProfile>>? _phoneAgents;

  /// Until then, only what a notice says about itself is known.
  void attach(Fleet fleet, Live<List<AgentProfile>> phoneAgents) {
    _fleet = fleet;
    _phoneAgents = phoneAgents;
  }

  /// [name] is used when the machine does not know the agent, or is not there.
  AgentFace of(String machineId, String agentId, {String? name}) {
    final machine = _fleet?.find(machineId);
    AgentHue? hue;
    String? found;
    if (machine != null) {
      for (final agent in machine.agents.all.value) {
        if (agent.id == agentId) found = agent.name;
      }
    }
    if (machine == null || machine.kind == MachineKind.phone) {
      for (final agent in _phoneAgents?.value ?? const <AgentProfile>[]) {
        if (agent.id != agentId) continue;
        found ??= agent.name;
        hue = hueIn(agent);
      }
    }
    final seed = '$machineId/$agentId';
    return AgentFace(
      id: seed,
      name: found ?? name ?? agentId,
      hue:
          hue ??
          AgentHue.parse(
            _preferences.text(hueSetting(machineId, agentId)).value,
            seed: seed,
          ),
    );
  }

  /// "Studio Mac". Null for this phone, which goes without saying.
  String? machineName(String machineId, Words words) {
    final machine = _fleet?.find(machineId);
    return machine == null || machine.kind == MachineKind.phone
        ? null
        : machine.nameFor(words);
  }
}
