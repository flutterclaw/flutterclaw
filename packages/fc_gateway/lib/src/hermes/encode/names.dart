import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Name of an agent on the wire, where agents are called profiles. The default
/// one is `default`, whatever its id.
String profileName(AgentProfile agent) =>
    agent.isDefault ? defaultProfile : agent.id;

const String defaultProfile = 'default';

/// The agent behind a profile name. Null when there is none.
AgentProfile? agentNamed(ClawRuntime runtime, String name) =>
    name == defaultProfile
    ? runtime.agents.defaultAgent
    : runtime.agents.find(name);

/// Name of the agent of [agentId], which may have been deleted meanwhile.
String profileNameOf(ClawRuntime runtime, String agentId) =>
    switch (runtime.agents.find(agentId)) {
      final AgentProfile agent => profileName(agent),
      null => agentId,
    };

/// Hermes sends instants as floating-point epoch seconds.
double? epochOrNull(DateTime? moment) => moment?.epochSeconds;

/// The efforts of Hermes, some of which are other words for ours. Null when it
/// is none of them.
ReasoningEffort? effortNamed(String name) =>
    switch (name.trim().toLowerCase()) {
      'none' || 'false' || 'disabled' || 'off' => ReasoningEffort.none,
      'minimal' => ReasoningEffort.minimal,
      'low' => ReasoningEffort.low,
      'medium' => ReasoningEffort.medium,
      'high' => ReasoningEffort.high,
      'xhigh' => ReasoningEffort.xhigh,
      'max' || 'ultra' || 'persistent' => ReasoningEffort.max,
      _ => null,
    };

/// A model as clients name it: [provider] apart, or in front as
/// `provider/model`. A model without a provider is looked for at the provider of
/// [near]. Null when nothing fits.
ModelRef? modelNamed(
  ClawRuntime runtime,
  String model, {
  String? provider,
  ModelRef? near,
}) {
  final name = model.trim();
  if (name.isEmpty) return null;
  final ids = {for (final view in runtime.models.providers) view.id};
  if (provider != null && provider.trim().isNotEmpty) {
    final id = provider.trim();
    if (!ids.contains(id)) return null;
    return ModelRef(
      id,
      name.startsWith('$id/') ? name.substring(id.length + 1) : name,
    );
  }
  final parsed = ModelRef.tryParse(name);
  if (parsed != null && ids.contains(parsed.provider)) return parsed;
  final home = near ?? runtime.models.defaultModel;
  return home == null ? null : ModelRef(home.provider, name);
}

/// The model a session uses: its own choice, or that of its agent.
ModelRef? modelOfSession(ClawRuntime runtime, SessionRecord session) {
  if (session.model case final own?) return own;
  final agent = runtime.agents.find(session.agentId);
  return agent == null ? null : runtime.models.modelOf(agent);
}
