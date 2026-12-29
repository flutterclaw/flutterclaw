import 'dart:math';

import '../../api/agent.dart';
import '../../kernel/kernel.dart';

/// The agent whose conversation started the helper at work in [sessionId], when
/// that is another one than the helper is. Null for every other session.
AgentProfile? delegatorOf(Kernel kernel, String? sessionId) {
  if (sessionId == null) return null;
  final row = kernel.store.subagents.ofSession(sessionId);
  if (row == null) return null;
  final parent = kernel.store.sessions.find(row.parentSessionId);
  final own = kernel.store.sessions.find(sessionId);
  if (parent == null || own == null || parent.agentId == own.agentId) {
    return null;
  }
  return kernel.agents.find(parent.agentId);
}

/// [agent] as a helper of [delegator]: without the tools either of them lacks,
/// and asking as often as the stricter of the two. Otherwise an agent could get
/// done by another what the user keeps it from doing.
AgentProfile boundBy(AgentProfile agent, AgentProfile delegator) =>
    agent.copyWith(
      disabledToolsets: {
        ...agent.disabledToolsets,
        ...delegator.disabledToolsets,
      },
      // The modes are listed from the strictest one.
      approvalMode: ApprovalMode
          .values[min(agent.approvalMode.index, delegator.approvalMode.index)],
    );
