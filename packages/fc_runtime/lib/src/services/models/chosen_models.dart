import 'package:fc_llm/fc_llm.dart';

import '../../kernel/kernel.dart';

/// The models the user has chosen: the default, its fallbacks and those of the
/// agents.
Set<ModelRef> chosenModels(Kernel kernel) => {
  ?kernel.models.defaultModel,
  ...?kernel.models.defaultFallbacks,
  for (final agent in kernel.agents.all) ...[?agent.model, ...?agent.fallbacks],
};
