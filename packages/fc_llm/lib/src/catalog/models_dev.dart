import 'package:fc_core/fc_core.dart';

import '../model/model_info.dart';
import '../model/request.dart';
import 'model_table.dart';
import 'recommended.dart';

/// Names of our providers in the data of models.dev. Nous Portal is not in it.
const Map<String, String> _names = {
  'openrouter': 'openrouter',
  'anthropic': 'anthropic',
  'openai': 'openai',
  'google': 'gemini',
  'xai': 'xai',
  'deepseek': 'deepseek',
  'groq': 'groq',
  'mistral': 'mistral',
  'ollama-cloud': 'ollama-cloud',
  'opencode-go': 'opencode-go',
  'amazon-bedrock': 'bedrock',
};

/// Takes the models an agent can use out of `https://models.dev/api.json`.
Map<String, List<ModelInfo>> readModelsDev(JsonMap json) => {
  for (final MapEntry(key: theirs, value: ours) in _names.entries)
    ours: _provider(ours, json.object(theirs)?.object('models') ?? const {}),
};

List<ModelInfo> _provider(String provider, JsonMap models) {
  final found = <(String released, ModelInfo model)>[];
  for (final entry in models.values.map(asJsonMap).nonNulls) {
    final model = _model(provider, entry);
    if (model == null) continue;
    found.add((entry.str('release_date') ?? '', model));
  }
  final hasGlobal = {
    for (final (_, model) in found)
      if (model.ref.model.startsWith('global.')) bareModelId(model.ref.model),
  };
  // Bedrock lists every model once per region. The global one costs least.
  found.removeWhere((entry) {
    final id = entry.$2.ref.model;
    if (provider != 'bedrock' || id.startsWith('global.')) return false;
    return bareModelId(id) != id || hasGlobal.contains(id);
  });
  return sortModels(provider, found);
}

/// Recommended models first, then the newest.
List<ModelInfo> sortModels(
  String provider,
  List<(String released, ModelInfo model)> models,
) {
  final first = recommendedModels[provider] ?? const [];
  int rank(ModelInfo model) {
    final index = first.indexOf(model.ref.model);
    return index < 0 ? first.length : index;
  }

  models.sort((a, b) {
    final byRank = rank(a.$2) - rank(b.$2);
    if (byRank != 0) return byRank;
    final byDate = b.$1.compareTo(a.$1);
    return byDate != 0 ? byDate : a.$2.ref.model.compareTo(b.$2.ref.model);
  });
  return [for (final (_, model) in models) model];
}

ModelInfo? _model(String provider, JsonMap entry) {
  final id = entry.text('id');
  final limit = entry.object('limit');
  final context = limit?.integer('context') ?? 0;
  final modalities = entry.object('modalities') ?? const {};
  if (id == null ||
      context < 8192 ||
      !entry.flag('tool_call') ||
      entry.str('status') == 'deprecated' ||
      !modalities.strings('output').contains('text') ||
      !writesText(id)) {
    return null;
  }
  final cost = entry.object('cost');
  return ModelInfo(
    ref: ModelRef(provider, id),
    name: entry.text('name'),
    contextWindow: context,
    maxOutput: limit?.integer('output'),
    efforts: _efforts(entry),
    supportsTemperature: entry.flag('temperature', orElse: true),
    inputs: {'text', ...modalities.strings('input')},
    price: cost == null
        ? null
        : ModelPrice(
            input: cost.number('input') ?? 0,
            output: cost.number('output') ?? 0,
            cacheRead: cost.number('cache_read'),
            cacheWrite: cost.number('cache_write'),
          ),
  );
}

List<ReasoningEffort> _efforts(JsonMap entry) {
  final levels = <ReasoningEffort>{};
  for (final option in entry.objects('reasoning_options')) {
    levels.addAll(switch (option.str('type')) {
      'effort' => parseEfforts(option.list('values')),
      'toggle' => const [ReasoningEffort.none],
      // The transport turns levels into budgets.
      'budget_tokens' => const [
        ReasoningEffort.low,
        ReasoningEffort.medium,
        ReasoningEffort.high,
        ReasoningEffort.xhigh,
      ],
      _ => const [],
    });
  }
  // A switch without levels: any level means "on".
  if (levels.length == 1 && levels.single == ReasoningEffort.none) {
    levels.add(ReasoningEffort.high);
  }
  return levels.toList()..sort((a, b) => a.index - b.index);
}
