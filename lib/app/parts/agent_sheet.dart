import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../agent_look.dart';
import '../look/machines.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';

/// Lets the user choose one of all agents. Null when they choose none.
///
/// [title] defaults to a question that fits a new chat.
Future<AgentSummary?> showAgentSheet(
  BuildContext context, {
  String? title,
  AgentSummary? chosen,
  bool Function(Machine machine)? where,
}) => showFcSheet(
  context,
  title: title ?? context.words.pickAgent,
  builder: (context) => _AgentSheet(chosen: chosen, where: where),
);

class _AgentSheet extends ConsumerWidget {
  const _AgentSheet({required this.chosen, required this.where});

  final AgentSummary? chosen;

  /// Leaves out machines that cannot do what the choice is for.
  final bool Function(Machine machine)? where;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final machines = [
      for (final machine in ref.watch(fleetProvider).machines.watch(context))
        if (where?.call(machine) ?? true)
          (machine: machine, agents: machine.agents.all.watch(context)),
    ].where((group) => group.agents.isNotEmpty).toList();
    if (machines.isEmpty) {
      return SingleChildScrollView(
        child: FcEmpty(icon: FcIcon.agents, title: words.pickAgentNone),
      );
    }
    return CustomScrollView(
      slivers: [
        for (final (:machine, :agents) in machines)
          FcSliverSection(
            header: machines.length > 1 ? machine.nameIn(context) : null,
            itemCount: agents.length,
            itemBuilder: (context, index) {
              final agent = agents[index];
              return FcCheckRow.single(
                leading: OrbOf(agent),
                title: agent.name,
                subtitle: switch (machine.link.watch(context)) {
                  LinkUp() || LinkResting() => agent.description,
                  _ => words.pickAgentUnreachable,
                },
                selected:
                    agent.machineId == chosen?.machineId &&
                    agent.id == chosen?.id,
                onTap: () => Navigator.pop(context, agent),
              );
            },
          ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
