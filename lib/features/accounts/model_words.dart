import 'package:fc_llm/fc_llm.dart' show ModelInfo, ModelRef;

import '../../words/words.dart';

extension ModelWords on Words {
  /// The name for people, or the id where nothing else is known.
  String modelTitle(ModelRef ref, ModelInfo? info) => info?.name ?? ref.model;

  /// What a model is good at, in a few words. Empty when nothing is worth
  /// saying.
  String modelTraits(ModelInfo info) => [
    if (info.supportsImages) accountsModelSees,
    if (info.contextWindow >= 500000)
      accountsModelVeryLong
    else if (info.contextWindow >= 150000)
      accountsModelLong
    else if (info.contextWindow < 40000)
      accountsModelShort,
    if (info.efforts.isNotEmpty) accountsModelThinks,
    if (!info.supportsTools) accountsModelNoTools,
  ].join(' · ');

  /// Null when the price is not known.
  String? modelCost(ModelInfo info) => switch (info.price) {
    null => null,
    final price when price.input == 0 && price.output == 0 => accountsModelFree,
    final price => accountsModelPrice(
      dollars(price.input),
      dollars(price.output),
    ),
  };

  /// Both lines below the name of a model.
  String? modelFacts(ModelInfo info) {
    final lines = [modelTraits(info), ?modelCost(info)]
      ..removeWhere((line) => line.isEmpty);
    return lines.isEmpty ? null : lines.join('\n');
  }
}
