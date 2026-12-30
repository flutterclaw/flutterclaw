import 'package:fc_client/fc_client.dart' show ModelOption;
import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show ReasoningEffort;
import 'package:flutter/widgets.dart';

import '../../../app/parts/model_sheet.dart' show EffortWords;
import '../../../words/words.dart';

/// How hard [model] can think, weakest first. Empty when there is no choice.
List<ReasoningEffort> effortsOf(ModelOption? model) => [
  for (final name in model?.efforts ?? const <String>[])
    ?ReasoningEffort.values.asNameMap()[name],
];

extension EffortMeaning on Words {
  /// What it means for the person who waits for the answer.
  String? aboutEffort(ReasoningEffort effort) => switch (effort) {
    ReasoningEffort.none => agentsEffortNoneMore,
    ReasoningEffort.minimal => null,
    ReasoningEffort.low => agentsEffortLowMore,
    ReasoningEffort.medium => agentsEffortMediumMore,
    ReasoningEffort.high => agentsEffortHighMore,
    ReasoningEffort.xhigh => null,
    ReasoningEffort.max => agentsEffortMaxMore,
  };
}

/// How hard the model thinks, with a menu that says what each choice is for.
class AgentEffortRow extends StatelessWidget {
  const AgentEffortRow({
    required this.efforts,
    required this.chosen,
    required this.onChosen,
    super.key,
  });

  final List<ReasoningEffort> efforts;

  /// Null leaves it to the model.
  final ReasoningEffort? chosen;
  final ValueChanged<ReasoningEffort?> onChosen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final chosen = this.chosen;
    return FcMenu(
      actions: [
        FcAction(
          label: words.agentsEffortAuto,
          subtitle: words.agentsEffortAutoMore,
          selected: chosen == null,
          onSelected: () => onChosen(null),
        ),
        for (final level in efforts)
          FcAction(
            label: words.effort(level.name),
            subtitle: words.aboutEffort(level),
            selected: level == chosen,
            onSelected: () => onChosen(level),
          ),
      ],
      builder: (context, open) => FcRow(
        icon: FcIcon.effort,
        title: words.pickEffort,
        value: chosen == null
            ? words.agentsEffortAuto
            : words.effort(chosen.name),
        trailing: const FcRowArrow.choice(),
        disclosure: false,
        onTap: open,
      ),
    );
  }
}
