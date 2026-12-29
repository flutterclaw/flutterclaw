import 'package:fc_llm/fc_llm.dart';

import '../../api/agent.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../turn.dart';

/// Models that can hold a call in [session], in the order in which they are to
/// be tried. Empty when no account can.
///
/// By itself only the provider that reads the conversation anyway is used:
/// whose servers hear the voice of the user is theirs to decide.
List<LiveModel> callModelsFor(
  Kernel kernel,
  SessionRecord session,
  AgentProfile agent,
) {
  final chosen = kernel.setting('voice_call.provider', 'auto').trim();
  if (chosen == 'off') return const [];
  final isAuto = chosen.isEmpty || chosen == 'auto';
  final own = modelsFor(kernel, session, agent).firstOrNull;
  final provider = isAuto ? own?.provider : chosen;
  if (provider == null || !callProviders(kernel).contains(provider)) {
    return const [];
  }
  final name = kernel.setting('voice_call.model', '').trim();
  return [
    if (name.isNotEmpty)
      ?kernel.llm.liveModel(ModelRef(provider, name))
    else
      ...kernel.llm.liveModels(provider),
  ];
}

/// Ids of the connected providers that can hold calls.
List<String> callProviders(Kernel kernel) => [
  for (final provider in kernel.models.providers)
    if (provider.isConfigured && kernel.llm.liveModels(provider.id).isNotEmpty)
      provider.id,
];
