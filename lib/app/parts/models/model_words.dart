import 'package:fc_client/fc_client.dart' show ModelOption;
import 'package:fc_llm/fc_llm.dart' show ModelRole, PriceLevel;

import '../../../words/words.dart';
import 'model_shelf.dart';

/// What is said about a model in one line, to look at and to listen to.
typedef ModelLine = ({String shown, String spoken});

extension ModelShelfWords on Words {
  /// What is wrong with the account of [option]. Null when nothing is known.
  String? problemOf(ModelOption option) =>
      option.warning ??
      (option.isUnreachable ? pickModelNoAnswer(companyOf(option)) : null);

  /// Why the model is recommended, in one of a few plain words. With the best
  /// ones of several accounts next to each other, [isOneOfMany], it says of whom.
  String? reasonOf(ShelfModel model, {bool isOneOfMany = false}) =>
      switch (model.role) {
        ModelRole.best when isOneOfMany => pickModelBestOf(
          companyOf(model.option),
        ),
        ModelRole.best => pickModelBest,
        ModelRole.strongest => pickModelStrongest,
        ModelRole.fast =>
          paysByPlan(model.option.provider) ? pickModelFastPlan : pickModelFast,
        null => null,
      };

  /// One line about [model]: why it is recommended, or whether it sees pictures,
  /// and about what it costs. With [saysCompany] also through whom it is used,
  /// unless its maker is the same.
  ModelLine? factsOf(
    ShelfModel model, {
    bool saysReason = true,
    bool saysCompany = false,
    bool isOneOfMany = false,
  }) {
    final option = model.option;
    final company = companyOf(option);
    final reason = saysReason
        ? reasonOf(model, isOneOfMany: isOneOfMany)
        : null;
    // The most capable one costs the most, also where nobody says how much.
    final price =
        priceOf(model.level) ??
        (model.role == ModelRole.strongest ? _more(option.provider) : null);
    // For a free one this is the reason to take it.
    final isFreeFirst = reason == null && model.isFree;
    final facts = [
      ?reason,
      if (reason == null && option.seesImages == false) pickModelNoImages,
      if (reason == null && option.seesImages == true) pickModelSees,
      if (saysCompany &&
          model.maker != null &&
          model.maker != company &&
          !(isOneOfMany && model.role == ModelRole.best))
        pickModelVia(company),
    ];
    if (facts.isEmpty && price == null) return null;
    List<String> all(String? price) => [
      if (isFreeFirst) ?price,
      ...facts,
      if (!isFreeFirst) ?price,
    ];
    return (
      shown: all(price?.shown).join(' · '),
      spoken: all(price?.spoken).join(', '),
    );
  }

  ModelLine _more(String provider) {
    final more = paysByPlan(provider) ? pickModelPlanMore : pickModelCostsMore;
    return (shown: more, spoken: more);
  }

  /// "Free" or up to three dollar signs, which a screen reader says in words.
  ModelLine? priceOf(PriceLevel? level) => switch (level) {
    null => null,
    PriceLevel.free => (shown: pickModelFree, spoken: pickModelFree),
    PriceLevel.low => (shown: r'$', spoken: pickPriceLow),
    PriceLevel.medium => (shown: _dollars(2), spoken: pickPriceMedium),
    PriceLevel.high => (shown: _dollars(3), spoken: pickPriceHigh),
  };

  /// With word joiners, or a line could end between two of them.
  static String _dollars(int count) => List.filled(count, r'$').join('\u2060');
}
