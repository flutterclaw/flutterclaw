import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../model/media_work.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import 'estimates.dart';
import 'listed_media.dart';
import 'makers.dart';
import 'model_table.dart';

/// What a provider says about one of its models. Most say little; null means
/// that the catalog has to know.
@immutable
final class ListedModel {
  const ListedModel(
    this.id, {
    this.name,
    this.contextWindow,
    this.maxOutput,
    this.efforts,
    this.defaultEffort,
    this.supportsTools,
    this.supportsTemperature,
    this.inputs,
    this.price,
    this.trainsOnChats,
  });

  final String id;
  final String? name;
  final int? contextWindow;
  final int? maxOutput;
  final List<ReasoningEffort>? efforts;
  final ReasoningEffort? defaultEffort;
  final bool? supportsTools;
  final bool? supportsTemperature;
  final Set<String>? inputs;
  final ModelPrice? price;
  final bool? trainsOnChats;

  /// With what the server says elsewhere. Null leaves a value as it is, except
  /// for the context window, where the other place is the better one.
  ListedModel withDetails({
    required int? contextWindow,
    List<ReasoningEffort>? efforts,
    ReasoningEffort? defaultEffort,
    bool? supportsTools,
    Set<String>? inputs,
  }) => ListedModel(
    id,
    name: name,
    contextWindow: contextWindow,
    maxOutput: maxOutput,
    efforts: efforts ?? this.efforts,
    defaultEffort: defaultEffort ?? this.defaultEffort,
    supportsTools: supportsTools ?? this.supportsTools,
    supportsTemperature: supportsTemperature,
    inputs: inputs ?? this.inputs,
    price: price,
    trainsOnChats: trainsOnChats,
  );

  /// Fills the gaps with [known]. The result is an estimate only if both the
  /// provider and the catalog are silent about the context window.
  ModelInfo over(ModelInfo known) => ModelInfo(
    ref: ModelRef(known.ref.provider, id),
    name: name ?? known.name,
    contextWindow: contextWindow ?? known.contextWindow,
    maxOutput: maxOutput ?? known.maxOutput,
    efforts: efforts ?? known.efforts,
    defaultEffort: defaultEffort ?? known.defaultEffort,
    supportsTools: supportsTools ?? known.supportsTools,
    supportsTemperature: supportsTemperature ?? known.supportsTemperature,
    inputs: inputs ?? known.inputs,
    price: price ?? known.price,
    isEstimate: known.isEstimate && contextWindow == null,
    isSaidToTrain: trainsOnChats ?? known.isSaidToTrain,
  );
}

/// Reads a model list in any of the shapes providers use.
List<ListedModel> readModelList(JsonMap json) => [
  for (final entry in modelEntries(json)) ?_read(entry),
];

ListedModel? _read(JsonMap entry) {
  // The list for ChatGPT plans has slugs, Google has resource names.
  final id = entry.text('id') ?? entry.text('slug') ?? entry.text('name');
  if (id == null) return null;
  final isGoogle = id.startsWith('models/');
  if (isGoogle &&
      !entry
          .strings('supportedGenerationMethods')
          .contains('generateContent')) {
    return null;
  }
  if (entry.containsKey('visibility') && entry.str('visibility') != 'list') {
    return null;
  }
  // OpenCode says what kind each of its models is. Its free ones answer only
  // in its own program.
  final isOpenCode = entry.containsKey('recommended_api');
  if (isOpenCode && (entry.str('type') != 'chat' || id.endsWith('-free'))) {
    return null;
  }
  final limit = entry.object('limit');
  final bare = isGoogle ? id.substring('models/'.length) : id;
  if (!writesText(bare)) return null;
  // A model for pictures or for recordings only. Voxtral chats as well.
  if (mediaTaskOf(id, entry) case final task?
      when _kindOf(entry) == task ||
          mediaTaskByName(id) == task && !tailOf(id).startsWith('voxtral')) {
    return null;
  }
  final architecture = entry.object('architecture');
  final outputs = architecture?.strings('output_modalities') ?? const [];
  if (outputs.isNotEmpty && !outputs.contains('text')) return null;
  final parameters = entry.strings('supported_parameters');
  final hasParameters = parameters.isNotEmpty;
  final top = entry.object('top_provider');
  final capabilities = entry.object('capabilities');
  final modalities =
      architecture?.strings('input_modalities') ??
      (isOpenCode
          ? _kinds(entry.object('modalities')?.strings('input') ?? const [])
          : entry.strings('input_modalities'));
  final name =
      entry.text('display_name') ??
      entry.text('displayName') ??
      (id == entry.str('name') ? null : entry.text('name'));
  return ListedModel(
    bare,
    name: name == null ? null : nameWithoutMaker(bare, name),
    contextWindow: _positive([
      // LM Studio, next to what the model could do.
      entry.integer('loaded_context_length'),
      entry.integer('context_length'),
      top?.integer('context_length'),
      limit?.integer('context'),
      entry.integer('context_window'),
      entry.integer('max_context_length'),
      entry.integer('max_model_len'),
      entry.integer('max_input_tokens'),
      entry.integer('inputTokenLimit'),
      entry.object('meta')?.integer('n_ctx'),
      windowIfTrainedFor(entry.object('meta')?.integer('n_ctx_train')),
    ]),
    maxOutput: _positive([
      top?.integer('max_completion_tokens'),
      entry.integer('max_completion_tokens'),
      entry.integer('max_tokens'),
      entry.integer('outputTokenLimit'),
      limit?.integer('output'),
    ]),
    efforts: _efforts(entry, parameters, capabilities),
    defaultEffort: _defaultEffort(entry.object('reasoning')),
    supportsTools: hasParameters
        ? parameters.contains('tools')
        : isOpenCode
        ? capabilities?.object('tools')?.boolean('supported')
        : capabilities?.boolean('function_calling'),
    supportsTemperature: hasParameters
        ? parameters.contains('temperature')
        : null,
    inputs: modalities.isEmpty
        ? null
        : {
            'text',
            for (final input in modalities) input == 'file' ? 'pdf' : input,
          },
    price: isOpenCode
        ? _openCodePrice(entry.object('cost')?.object('text'))
        : _price(entry.object('pricing')),
    trainsOnChats: entry.object('go')?.boolean('training'),
  );
}

/// What the server says the model is, without a look at its name.
MediaTask? _kindOf(JsonMap entry) => mediaTaskOf('', {
  for (final key in const ['type', 'model_type', 'mode', 'task'])
    key: entry[key],
});

int? _positive(List<int?> candidates) =>
    candidates.nonNulls.where((n) => n > 0).firstOrNull;

List<ReasoningEffort>? _efforts(
  JsonMap entry,
  List<String> parameters,
  JsonMap? capabilities,
) {
  final reasoning = entry.object('reasoning');
  if (reasoning != null) {
    final levels = parseEfforts(reasoning.list('supported_efforts'));
    if (levels.isNotEmpty) {
      return [
        if (!reasoning.flag('mandatory') &&
            !levels.contains(ReasoningEffort.none))
          ReasoningEffort.none,
        ...levels,
      ];
    }
  }
  final thinking = capabilities?.object('reasoning');
  if (thinking != null) return parseEfforts(thinking.list('effort'));
  final claude = capabilities?.object('effort');
  if (claude != null) {
    return parseEfforts([
      for (final MapEntry(:key, :value) in claude.entries)
        if (asJsonMap(value)?.flag('supported') ?? false) key,
    ]);
  }
  final listed = entry.objects('supported_reasoning_levels');
  if (listed.isNotEmpty) {
    return parseEfforts(listed.map((level) => level['effort']));
  }
  if (parameters.isNotEmpty && !parameters.contains('reasoning')) {
    return const [];
  }
  return null;
}

/// What OpenRouter says about a model that nobody gives a level. It also names
/// a level for models that do not think by themselves.
ReasoningEffort? _defaultEffort(JsonMap? reasoning) {
  final thinks =
      reasoning?.boolean('default_enabled') ??
      (reasoning?.boolean('mandatory') ?? false ? true : null);
  return switch (thinks) {
    null => null,
    false => ReasoningEffort.none,
    true => parseEfforts([reasoning!['default_effort']]).firstOrNull,
  };
}

/// `image/png` and `application/pdf` as the kinds of input we know.
List<String> _kinds(List<String> types) => {
  for (final type in types)
    type == 'application/pdf' ? 'pdf' : type.split('/').first,
}.toList();

/// Per million tokens.
ModelPrice? _openCodePrice(JsonMap? text) {
  final input = text?.object('input');
  final into = input?.number('price');
  final out = text?.object('output')?.number('price');
  if (into == null || out == null) return null;
  return ModelPrice(
    input: into.toDouble(),
    output: out.toDouble(),
    cacheRead: input?.object('cache')?.number('read')?.toDouble(),
  );
}

/// Prices come per token and as text.
ModelPrice? _price(JsonMap? pricing) {
  double? perMillion(String key) {
    final value = pricing?.number(key);
    return value == null || value < 0 ? null : value * 1e6;
  }

  final input = perMillion('prompt');
  final output = perMillion('completion');
  if (input == null || output == null) return null;
  return ModelPrice(
    input: input,
    output: output,
    cacheRead: perMillion('input_cache_read'),
    cacheWrite: perMillion('input_cache_write'),
  );
}
