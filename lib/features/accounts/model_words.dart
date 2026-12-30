import 'package:fc_llm/fc_llm.dart' show ModelInfo, ModelRef, priceLevelOf;

import '../../app/parts/models/model_shelf.dart' show paysByPlan;
import '../../app/parts/models/model_words.dart';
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

  /// What it is good at, and about what it costs. Null when nothing is known.
  String? modelFacts(ModelInfo info) {
    final facts = [
      modelTraits(info),
      if (info.price case final price? when !paysByPlan(info.ref.provider))
        ?priceOf(priceLevelOf(price))?.spoken,
    ]..removeWhere((fact) => fact.isEmpty);
    return facts.isEmpty ? null : facts.join('\n');
  }
}
