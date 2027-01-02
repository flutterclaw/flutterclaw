import 'package:fc_llm/fc_llm.dart';

import '../../api/agent.dart';
import '../../kernel/kernel.dart';
import '../../services/models/chosen_models.dart';
import '../text_window.dart';
import '../tool_failure.dart';

/// The agent a model means: by its id, or by a name that only one has.
AgentProfile? agentNamed(Kernel kernel, String reference) {
  final wanted = reference.trim();
  if (kernel.agents.find(wanted) case final agent?) return agent;
  final lower = wanted.toLowerCase();
  final named = [
    for (final agent in kernel.agents.all)
      if (agent.name.toLowerCase() == lower) agent,
  ];
  return named.length == 1 ? named.single : null;
}

/// [agentNamed], or a failure that says which agents there are.
AgentProfile requireAgentNamed(Kernel kernel, String reference) =>
    agentNamed(kernel, reference) ??
    (throw ToolFailure(
      'There is no agent "${oneLine(reference, 80)}". The agents are: '
      '${[for (final agent in kernel.agents.all) agent.id].join(', ')}.',
    ));

/// The model written as `provider/model`, of a provider that is set up.
ModelRef requireModel(Kernel kernel, String name) {
  final ref = ModelRef.tryParse(name.trim());
  final configured = [
    for (final provider in kernel.models.providers)
      if (provider.isConfigured) provider.id,
  ];
  if (ref == null || !configured.contains(ref.provider)) {
    throw ToolFailure(
      'Write the model as provider/model. The providers that are set up are: '
      '${configured.isEmpty ? 'none' : configured.join(', ')}.',
    );
  }
  return ref;
}

/// [requireModel] for a helper, about which nobody is asked. One that trains on
/// chats has to be the user's own choice.
ModelRef requireHelperModel(Kernel kernel, String name) {
  final ref = requireModel(kernel, name);
  if (kernel.models.info(ref).trainsOnChats &&
      !chosenModels(kernel).contains(ref)) {
    throw ToolFailure(
      'The company behind "$ref" trains on what it reads, so only the user may '
      'choose it. Use another model, or leave it out.',
    );
  }
  return ref;
}
