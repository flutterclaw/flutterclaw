import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/session.dart';
import '../../kernel/kernel.dart';

/// What a conversation runs on and has used so far, as `/status` and `/usage`
/// know it, for the model to tell.
JsonMap sessionStatus(Kernel kernel, SessionRecord session) {
  final agent = kernel.agents.find(session.agentId);
  final model =
      session.model ?? (agent == null ? null : kernel.models.modelOf(agent));
  final helpers = [
    for (final row in kernel.store.subagents.below(session.id))
      ?kernel.store.sessions.find(row.sessionId),
  ];
  return withoutNulls({
    'session_id': session.id,
    'title': session.title,
    'agent': agent?.name ?? session.agentId,
    'model': ?model?.toString(),
    'thinking': (session.effort ?? agent?.effort)?.name,
    'started': session.startedAt.toIso8601String(),
    'messages': session.messageCount,
    'is_running': session.isRunning,
    'context_tokens': session.contextTokens,
    'context_window': model == null
        ? null
        : kernel.models.info(model).contextWindow,
    ..._spent([session]),
    if (helpers.isNotEmpty)
      'its_subagents': {'count': helpers.length, ..._spent(helpers)},
  });
}

JsonMap _spent(List<SessionRecord> sessions) {
  var usage = LlmUsage.zero;
  double? cost;
  for (final session in sessions) {
    usage += session.usage;
    if (session.costUsd case final value?) cost = (cost ?? 0) + value;
  }
  return {
    'tokens_read': usage.contextTokens,
    'of_them_from_cache': usage.cacheRead,
    'tokens_written': usage.output,
    'requests': usage.calls,
    'estimated_cost_usd': cost == null
        ? 'unknown, because the price is not known'
        : _money(cost),
  };
}

/// What all agents have used in the last 30 days.
JsonMap recentUsage(Kernel kernel) {
  var tokens = 0;
  double? cost;
  for (final row in kernel.usage.daily(
    since: kernel.now.subtract(const Duration(days: 30)),
  )) {
    tokens += row.usage.total;
    if (row.costUsd case final value?) cost = (cost ?? 0) + value;
  }
  return {
    'tokens': tokens,
    if (cost != null) 'estimated_cost_usd': _money(cost),
  };
}

double _money(double usd) => double.parse(usd.toStringAsFixed(4));
