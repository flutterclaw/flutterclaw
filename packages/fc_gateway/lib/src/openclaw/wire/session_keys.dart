import 'package:fc_runtime/fc_runtime.dart';

/// Session keys of the OpenClaw protocol: `agent:<agent>:<rest>`.
abstract final class SessionKeys {
  static const String mainKey = 'main';

  static String mainOf(String agentId) => 'agent:$agentId:$mainKey';

  /// The two parts of a full key, or null when [key] is not one.
  static ({String agentId, String rest})? parse(String key) {
    if (!key.startsWith('agent:')) return null;
    final end = key.indexOf(':', 6);
    if (end <= 6 || end == key.length - 1) return null;
    return (agentId: key.substring(6, end), rest: key.substring(end + 1));
  }
}

/// The agent with this id. The first agent of an OpenClaw is called `main`, and
/// clients that do not know better ask for it: they get the default one.
AgentProfile? agentCalled(ClawRuntime runtime, String id) =>
    runtime.agents.find(id) ??
    (id == 'main' ? runtime.agents.defaultAgent : null);

/// What keys without an agent mean here. A client that keeps messages for later
/// sends it along, and they are not taken if the answer has changed since.
String routingContract(ClawRuntime runtime) => [
  'per-sender',
  SessionKeys.mainKey,
  runtime.agents.defaultAgent.id,
].join('|').toLowerCase();

/// The id to look for when a client wants the sessions or jobs of an agent.
String? agentFilter(ClawRuntime runtime, String? id) =>
    id == null ? null : agentCalled(runtime, id)?.id ?? id;
