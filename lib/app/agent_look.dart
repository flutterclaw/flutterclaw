import 'package:fc_client/fc_client.dart'
    show AgentSummary, Machine, MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../local/this_phone.dart' show AgentProfile;
import 'services/app_services.dart';
import 'state/live_watch.dart';

/// The color and the face of an agent, the same wherever it appears.
///
/// Agents of this phone have a color of their own, and until they have started
/// the one that they had last. Other machines do not know about colors, so the
/// app gives each agent one that stays the same, unless the user has chosen
/// another.
AgentHue hueOf(
  BuildContext context,
  WidgetRef ref, {
  required String machineId,
  required String agentId,
}) {
  final chosen = ref
      .watch(preferencesProvider)
      .text(hueSetting(machineId, agentId))
      .watch(context);
  final machine = ref.watch(fleetProvider).find(machineId);
  if (machine?.kind == MachineKind.phone) {
    final agents = ref.watch(thisPhoneProvider).agents.all.watch(context);
    for (final agent in agents) {
      if (agent.id == agentId) return hueIn(agent);
    }
  }
  return AgentHue.parse(chosen, seed: '$machineId/$agentId');
}

/// For agents of other machines; those of this phone are saved with the agent.
void chooseHue(WidgetRef ref, AgentSummary agent, AgentHue hue) =>
    ref
            .read(preferencesProvider)
            .text(hueSetting(agent.machineId, agent.id))
            .value =
        hue.name;

/// The color that an agent of this phone is saved with.
AgentHue hueIn(AgentProfile agent) =>
    AgentHue.values[agent.hue % AgentHue.values.length];

/// The name of the setting with the color of an agent.
String hueSetting(String machineId, String agentId) =>
    'hue_$machineId/$agentId';

/// The agent with [id], or at least its id when the machine has it no more.
AgentSummary agentOf(BuildContext context, Machine machine, String id) =>
    machine.agents.all
        .watch(context)
        .where((agent) => agent.id == id)
        .firstOrNull ??
    AgentSummary(machineId: machine.id, id: id, name: id);

/// The orb of an agent in its own color.
class OrbOf extends ConsumerWidget {
  const OrbOf(
    this.agent, {
    this.size = 40,
    this.state = OrbState.idle,
    this.isLabeled = false,
    super.key,
  });

  final AgentSummary agent;
  final double size;
  final OrbState state;

  /// Whether screen readers hear the name, because no text next to it says it.
  final bool isLabeled;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AgentOrb(
    hue: hueOf(context, ref, machineId: agent.machineId, agentId: agent.id),
    emoji: agent.emoji,
    size: size,
    state: state,
    label: isLabeled ? agent.name : null,
  );
}
