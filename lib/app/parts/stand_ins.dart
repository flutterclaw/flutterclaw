import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// [models] without [gone]. Without the last one of them, the user has not
/// decided any more; that none may take over is said in another way.
List<ModelRef>? fallbacksWithout(List<ModelRef>? models, ModelRef gone) {
  if (models == null || !models.contains(gone)) return models;
  return models.length == 1
      ? null
      : [
          for (final model in models)
            if (model != gone) model,
        ];
}

/// Who answers when the model does not: another account by itself, the models of
/// a list, or nobody.
class StandInSection extends StatelessWidget {
  const StandInSection({
    required this.header,
    required this.models,
    required this.rows,
    required this.addLabel,
    required this.onAuto,
    required this.onAdd,
    required this.onNever,
    this.autoLabel,
    this.autoText,
    this.busy = false,
    super.key,
  });

  final String header;

  /// Null while the user has not decided, empty for nobody.
  final List<ModelRef>? models;

  /// One for each of [models].
  final List<Widget> rows;
  final String addLabel;
  final VoidCallback onAuto;
  final VoidCallback onAdd;
  final VoidCallback onNever;

  /// What happens while the user has not decided, when that is not automatic.
  final String? autoLabel;
  final String? autoText;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final hasList = models?.isNotEmpty ?? false;
    return FcSection(
      header: header,
      footer: hasList ? words.pickStandInListMore : null,
      children: [
        FcCheckRow.single(
          title: autoLabel ?? words.pickStandInAuto,
          subtitle: autoText ?? words.pickStandInAutoMore,
          selected: models == null,
          onTap: onAuto,
        ),
        FcCheckRow.single(
          title: words.pickStandInNever,
          subtitle: words.pickStandInNeverMore,
          selected: models?.isEmpty ?? false,
          onTap: onNever,
        ),
        FcCheckRow.single(
          title: words.pickStandInList,
          subtitle: hasList ? null : words.pickStandInListHint,
          selected: hasList,
          // With a list there is nothing left to choose here.
          onTap: hasList ? () {} : onAdd,
        ),
        ...rows,
        if (hasList)
          FcButtonRow(
            label: addLabel,
            icon: FcIcon.add,
            busy: busy,
            onPressed: onAdd,
          ),
      ],
    );
  }
}
