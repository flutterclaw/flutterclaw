import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The profile every Hermes has, cannot lose, and calls its default one. Agents
/// are called profiles on the wire, by their id, and the first agent of a phone
/// has this id. Which agent answers when nobody names one is something else:
/// Hermes calls that the active profile.
const String rootProfile = 'default';

/// The agent behind a profile name. Null when there is none.
AgentProfile? agentNamed(ClawRuntime runtime, String name) =>
    runtime.agents.find(name) ??
    // The first agent can be deleted on the phone, and clients do not know that.
    (name == rootProfile ? runtime.agents.defaultAgent : null);

/// Whether clients should take the agent for the root profile.
bool isRootProfile(ClawRuntime runtime, String agentId) =>
    agentNamed(runtime, rootProfile)?.id == agentId;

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

/// How clients are told the level [chosen] for [model], where empty stands for
/// "nobody has chosen one" and for "nothing is said to the model". For a level
/// that the model does not have it is the one that is used.
({String chosen, String used}) effortNames(
  ModelInfo? model,
  ReasoningEffort? chosen,
) {
  final used = model == null ? null : askedOf(model, chosen);
  return (
    chosen: chosen == null ? '' : (used ?? chosen).name,
    used: used?.name ?? '',
  );
}

/// One word for the level of an [agent], or of its [session], for an answer
/// that has no place for "nobody has chosen one". Then it is what the model
/// does, or the medium of Hermes when that is not known.
String effortWord(
  ClawRuntime runtime,
  AgentProfile? agent, [
  SessionRecord? session,
]) {
  final model = session != null
      ? modelOfSession(runtime, session)
      : agent == null
      ? null
      : runtime.models.modelOf(agent);
  final info = model == null ? null : runtime.models.info(model);
  final names = effortNames(info, session?.effort ?? agent?.effort);
  return [
    names.chosen,
    names.used,
    info?.defaultEffort?.name ?? '',
  ].firstWhere((name) => name.isNotEmpty, orElse: () => 'medium');
}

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
