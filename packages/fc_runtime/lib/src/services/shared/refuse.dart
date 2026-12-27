import '../../api/agent.dart';
import '../../api/refusal.dart';
import '../../kernel/kernel.dart';

/// A refusal because of what the caller sent.
RuntimeRefusal invalid(String field, String detail) => RuntimeRefusal(
  RefusalReason.invalidParams,
  field: field,
  fields: [field],
  detail: detail,
);

RuntimeRefusal notFound(String field, String detail) =>
    RuntimeRefusal(RefusalReason.notFound, field: field, detail: detail);

/// The agent [id], which may be `default`.
AgentProfile requireAgent(Kernel kernel, String id) =>
    kernel.agents.find(id) ?? (throw notFound('agent', 'No agent "$id".'));
