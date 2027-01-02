import 'package:meta/meta.dart';

import 'content.dart';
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
    this.defaultEffort,
    this.supportsTools = true,
    this.supportsTemperature = true,
    this.inputs = const {'text'},
    this.price,
    this.isEstimate = false,
    this.isSaidToTrain = false,
    this.fileTypes,
  });

  final ModelRef ref;

  /// Name to show, for example "Claude Sonnet 5.6".
  final String? name;

  /// Tokens the model can read and write in one call.
  final int contextWindow;
  final int? maxOutput;

  /// Empty when the model has no adjustable reasoning.
  final List<ReasoningEffort> efforts;

  /// How hard it thinks when nobody says anything. Null when that is not known.
  final ReasoningEffort? defaultEffort;
  final bool supportsTools;
  final bool supportsTemperature;

  /// `text`, `image`, `audio`, `video`, `pdf`.
  final Set<String> inputs;
  final ModelPrice? price;

  /// True when the model is not in the catalog and the values are guesses.
  final bool isEstimate;

  /// Whether its provider says that it trains on what people write.
  final bool isSaidToTrain;

  /// Whether the company behind it may keep what people write and train on it.
  /// Nobody gets such a model without having agreed.
  bool get trainsOnChats => isSaidToTrain || trainsByName(ref.model);

  /// MIME types that reach the model, with `video/*` for all of a kind. Null when
  /// nothing is known about its provider.
  final Set<String>? fileTypes;

  /// Whether the model can be sent [file] as it is.
  bool reads(MediaPart file) =>
      file.kind != 'text' &&
      inputs.contains(file.kind) &&
      (fileTypes == null ||
          fileTypes!.contains(file.mimeType) ||
          fileTypes!.contains('${file.kind}/*'));

  bool get supportsImages => inputs.contains('image');
}

/// Whether [id] names a model that is cheap or free because its company trains
/// on what people write. Few lists say so, but such ids do. The price tells
/// nothing: some of these cost money all the same.
bool trainsByName(String id) => _contributor.hasMatch(id);

final RegExp _contributor = RegExp(
  r'(?:^|[-/])contributor(?:$|[-:])',
  caseSensitive: false,
);

/// Looks up model data. Always answers: unknown models get safe estimates.
abstract interface class ModelCatalog {
  ModelInfo info(ModelRef ref);

  /// Models of [provider] suited to running an agent, best first.
  List<ModelInfo> modelsOf(String provider);
}
