import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/sessions.dart';
import '../wire/errors.dart';
import '../wire/params.dart';

/// Refuses [fields] that are filled in, because nothing here could honor them.
void refuseFields(Params params, List<String> fields) {
  for (final field in fields) {
    final value = params.raw(field);
    if (value == null || value == false || value == '') continue;
    throw OpenClawError.invalid('$field is not supported');
  }
}

/// Reads the name of a reasoning effort that [model] has.
ReasoningEffort readThinking(String word, ModelInfo? model) {
  final names = ThinkingLevels.of(model);
  final effort = ThinkingLevels.tryParse(word);
  if (effort == null || !names.contains(ThinkingLevels.nameOf(effort))) {
    throw OpenClawError.invalid(
      'invalid thinkingLevel (use ${names.join('|')})',
    );
  }
  return effort;
}

/// Reads a model as `provider/model`, or only its name for one of the provider
/// in use.
ModelRef? readModel(ClawRuntime runtime, String? text, {String? provider}) {
  final word = text?.trim() ?? '';
  if (word.isEmpty) return null;
  final known = {
    for (final provider in runtime.models.providers)
      if (provider.isConfigured) provider.id,
  };
  if (provider != null) return _checked(ModelRef(provider, word), known);
  final slash = word.indexOf('/');
  if (slash > 0 && known.contains(word.substring(0, slash))) {
    return ModelRef(word.substring(0, slash), word.substring(slash + 1));
  }
  // Some models have a slash in their own name.
  final current = runtime.models.defaultModel?.provider;
  if (slash < 0 && current != null) return ModelRef(current, word);
  return _checked(
    ModelRef(slash < 0 ? word : word.substring(0, slash), word),
    known,
  );
}

ModelRef _checked(ModelRef model, Set<String> known) {
  if (known.contains(model.provider)) return model;
  throw OpenClawError.invalid(
    'Unknown provider "${model.provider}". Use /models to list providers.',
  );
}
