import 'dart:math';

import '../../api/agent.dart';
import '../../kernel/kernel.dart';

/// The other agents the helper at work in [sessionId] works for: the one whose
/// conversation started it, and those further up. Empty for every other session.
List<AgentProfile> delegatorsOf(Kernel kernel, String? sessionId) {
  if (sessionId == null) return const [];
  final own = kernel.store.sessions.find(sessionId)?.agentId;
  final ids = {
    for (final row in kernel.store.subagents.chainOf(sessionId))
      ?kernel.store.sessions.find(row.parentSessionId)?.agentId,
  };
  return [
    for (final id in ids)
      if (id != own) ?kernel.agents.find(id),
  ];
}

/// [agent] as a helper of [delegators]: without the tools any of them lacks, and
/// asking as often as the strictest. Otherwise an agent could get
/// done by another what the user keeps it from doing.
AgentProfile boundBy(AgentProfile agent, List<AgentProfile> delegators) =>
    delegators.isEmpty
    ? agent
    : agent.copyWith(
        disabledToolsets: {
          ...agent.disabledToolsets,
          for (final other in delegators) ...other.disabledToolsets,
        },
        // The modes are listed from the strictest one.
        approvalMode:
            ApprovalMode.values[[
              agent.approvalMode.index,
              for (final other in delegators) other.approvalMode.index,
            ].reduce(min)],
      );
