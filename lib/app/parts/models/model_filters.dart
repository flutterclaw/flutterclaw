import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'model_shelf.dart';

/// What a list of models can be narrowed to.
enum ModelFilter {
  free,
  sees;

  bool lets(ShelfModel model) => switch (this) {
    free => model.isFree,
    sees => model.option.seesImages ?? false,
  };

  String label(Words words) => switch (this) {
    free => words.pickModelFree,
    sees => words.pickModelSees,
  };
}

/// Chips for the filters that would make a difference for [models]. Nothing when
/// there are none, or when the list is short.
class ModelFilters extends StatelessWidget {
  const ModelFilters({
    required this.models,
    required this.chosen,
    required this.onChanged,
    super.key,
  });

  final List<ShelfModel> models;
  final Set<ModelFilter> chosen;
  final ValueChanged<Set<ModelFilter>> onChanged;

  /// Those of [chosen] that a list of [models] has a chip for.
  static Set<ModelFilter> usefulOf(List<ShelfModel> models) =>
      models.length <= ShelfAccount.few
      ? const {}
      : {
          for (final filter in ModelFilter.values)
            if (models.any(filter.lets) && !models.every(filter.lets)) filter,
        };

  @override
  Widget build(BuildContext context) {
    final useful = usefulOf(models);
    if (useful.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        FcWidth.of(context).margin,
        FcSpace.x3,
        FcWidth.of(context).margin,
        0,
      ),
      child: Wrap(
        spacing: FcSpace.x2,
        runSpacing: FcSpace.x2,
        children: [
          for (final filter in useful)
            FcChip(
              label: filter.label(context.words),
              selected: chosen.contains(filter),
              onTap: () => onChanged(
                chosen.contains(filter)
                    ? chosen.difference({filter})
                    : {...chosen, filter},
              ),
            ),
        ],
      ),
    );
  }
}
