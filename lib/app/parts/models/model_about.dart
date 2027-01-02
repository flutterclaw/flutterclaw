import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'model_rows.dart';
import 'model_shelf.dart';
import 'model_words.dart';

/// All that is known about one model, also what only few people ask for: its
/// exact price, its size and its id.
class ModelAbout extends StatelessWidget {
  const ModelAbout({
    required this.model,
    required this.isChosen,
    required this.onUse,
    super.key,
  });

  final ShelfModel model;
  final bool isChosen;
  final VoidCallback onUse;

  /// Whether there is anything to show but the name.
  static bool hasFacts(ShelfModel model) =>
      model.option.price != null || model.option.contextWindow != null;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final option = model.option;
    final facts = words.factsOf(model);
    final isPlan = paysByPlan(option.provider);
    final price = option.price;
    final warning =
        words.problemOf(option) ??
        (model.trains ? words.pickModelTrainsText(option.name) : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          children: [
            FcRow(
              leading: MakerMark(model),
              title: option.name,
              subtitle: warning ?? facts?.shown,
              subtitleTone: warning == null ? null : FcTone.needsYou,
              semanticLabel: facts == null || warning != null
                  ? null
                  : '${option.name}, ${facts.spoken}',
            ),
            if (isPlan)
              FcRow(
                title: words.pickModelPrice,
                subtitle: words.pickModelInPlan,
              )
            else if (price != null)
              FcRow(
                title: words.pickModelPrice,
                subtitle: model.isFree
                    ? words.pickModelFree
                    : words.pickModelPriceOf(
                        words.dollars(price.input),
                        words.dollars(price.output),
                      ),
              ),
            if (option.contextWindow case final size?)
              FcRow(
                title: words.pickModelReads,
                subtitle: words.shortTokens(size),
              ),
            FcRow(title: words.pickModelAccount, subtitle: companyOf(option)),
            FcRow(title: words.pickModelId, subtitle: rawIdOf(option)),
          ],
        ),
        if (!isChosen)
          Padding(
            padding: EdgeInsets.fromLTRB(
              FcWidth.of(context).margin,
              FcSpace.x6,
              FcWidth.of(context).margin,
              0,
            ),
            child: FcButton(
              label: words.pickModelUse,
              expand: true,
              onPressed: onUse,
            ),
          ),
      ],
    );
  }
}
