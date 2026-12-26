import 'package:meta/meta.dart';

import 'request.dart';

/// Prices in US dollars per million tokens. Estimates, never invoices.
@immutable
final class ModelPrice {
  const ModelPrice({
    required this.input,
    required this.output,
    this.cacheRead,
    this.cacheWrite,
  });

  final double input;
  final double output;
  final double? cacheRead;
  final double? cacheWrite;
}

/// What is known about a model.
@immutable
final class ModelInfo {
  const ModelInfo({
    required this.ref,
    required this.contextWindow,
    this.name,
    this.maxOutput,
    this.efforts = const [],
    this.supportsTools = true,
    this.supportsTemperature = true,
    this.inputs = const {'text'},
    this.price,
    this.isEstimate = false,
  });

  final ModelRef ref;

  /// Name to show, for example "Claude Sonnet 5.6".
  final String? name;

  /// Tokens the model can read and write in one call.
  final int contextWindow;
  final int? maxOutput;

  /// Empty when the model has no adjustable reasoning.
  final List<ReasoningEffort> efforts;
  final bool supportsTools;
  final bool supportsTemperature;

  /// `text`, `image`, `audio`, `video`, `pdf`.
  final Set<String> inputs;
  final ModelPrice? price;

  /// True when the model is not in the catalog and the values are guesses.
  final bool isEstimate;

  bool get supportsImages => inputs.contains('image');
}

/// Looks up model data. Always answers: unknown models get safe estimates.
abstract interface class ModelCatalog {
  ModelInfo info(ModelRef ref);

  /// Models of [provider] suited to running an agent, best first.
  List<ModelInfo> modelsOf(String provider);
}
