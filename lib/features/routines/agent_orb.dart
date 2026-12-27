import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/state/live_watch.dart';

/// The agent of a routine, also when the machine no longer knows it.
AgentSummary? agentOf(BuildContext context, Machine machine, String agentId) =>
    machine.agents.all
        .watch(context)
        .where((agent) => agent.id == agentId)
        .firstOrNull;

/// The orb of the agent that runs a routine.
class RoutineOrb extends StatelessWidget {
  const RoutineOrb({
    required this.agent,
    required this.agentId,
    this.size = 40,
    this.isRunning = false,
    this.hasFailed = false,
    super.key,
  });

  final AgentSummary? agent;
  final String agentId;
  final double size;
  final bool isRunning;
  final bool hasFailed;

  @override
  Widget build(BuildContext context) {
    final state = isRunning
        ? OrbState.working
        : hasFailed
        ? OrbState.failed
        : OrbState.idle;
    return switch (agent) {
      final agent? => OrbOf(agent, size: size, state: state),
      null => AgentOrb(
        hue: AgentHue.forSeed(agentId),
        size: size,
        state: state,
      ),
    };
  }
}
