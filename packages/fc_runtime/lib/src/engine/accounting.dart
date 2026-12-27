import 'package:fc_llm/fc_llm.dart';

import '../kernel/kernel.dart';
import 'local_time.dart';

/// An estimate in dollars, or null when the price is not known.
double? costOf(ModelInfo model, LlmUsage usage) {
  final price = model.price;
  if (price == null) return null;
  return (usage.input * price.input +
          usage.output * price.output +
          usage.cacheRead * (price.cacheRead ?? price.input) +
          usage.cacheWrite * (price.cacheWrite ?? price.input)) /
      1000000;
}

/// Books a model call on its session and on the day. [contextTokens] is how full
/// the context window is afterwards; null leaves it, for calls beside the
/// conversation such as a title. [costUsd] is for work that is not paid by
/// tokens alone.
void bookUsage(
  Kernel kernel, {
  required String sessionId,
  required ModelRef model,
  required LlmUsage usage,
  int? contextTokens,
  double? costUsd,
}) {
  final session = kernel.store.sessions.require(sessionId);
  final cost = costUsd ?? costOf(kernel.models.info(model), usage);
  kernel.store.sessions.addUsage(
    sessionId,
    usage,
    contextTokens: contextTokens ?? session.contextTokens,
    costUsd: cost,
  );
  kernel.store.usage.add(
    day: today(kernel),
    agentId: session.agentId,
    model: model,
    source: session.source,
    usage: usage,
    costUsd: cost,
  );
}
