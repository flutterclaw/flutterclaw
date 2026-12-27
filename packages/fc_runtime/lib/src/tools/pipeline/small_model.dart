import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../kernel/kernel.dart';

/// Asks a model one question on behalf of a tool and returns its whole answer.
///
/// Uses the model for side tasks when one is set, then the agent's own. Throws
/// an [LlmException] or a [CancelledException]; null when no model is set up.
Future<String?> askSideModel(
  Kernel kernel, {
  required String agentId,
  required String system,
  required LlmMessage message,
  required LlmPurpose purpose,
  required CancelToken cancel,
  int maxOutputTokens = 1024,
  bool Function(ModelRef model)? accepts,
}) async {
  final agent = kernel.agents.find(agentId);
  final models = [
    ?ModelRef.tryParse(kernel.setting('auxiliary.model', '')),
    if (agent != null) ?kernel.models.modelOf(agent),
  ].where((model) => accepts == null || accepts(model)).toSet().toList();
  if (models.isEmpty) return null;
  LlmCompleted? completed;
  final events = kernel.llm.generate(
    LlmRequest(
      models: models,
      system: SystemPrompt.plain(system),
      messages: [message],
      cancel: cancel,
      purpose: purpose,
      pacing: CachePacing.oneShot,
      maxOutputTokens: maxOutputTokens,
    ),
  );
  await for (final event in events) {
    if (event is LlmCompleted) completed = event;
  }
  cancel.throwIfCancelled();
  return completed?.message.text;
}
