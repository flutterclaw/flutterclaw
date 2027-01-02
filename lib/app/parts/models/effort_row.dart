import 'package:fc_client/fc_client.dart' show ModelOption;
import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show ReasoningEffort;
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// How hard [model] can think, weakest first. Empty when there is no choice.
List<ReasoningEffort> effortsOf(ModelOption? model) => [
  for (final name in model?.efforts ?? const <String>[])
    ?ReasoningEffort.values.asNameMap()[name],
];

/// How hard a model thinks: one quiet row that opens a menu.
class EffortRow extends StatelessWidget {
  const EffortRow({
    required this.efforts,
    required this.chosen,
    required this.onChosen,
    super.key,
  });

  /// Weakest first.
  final List<String> efforts;

  /// Null or empty when nobody has chosen one.
  final String? chosen;
  final ValueChanged<String> onChosen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final value = (chosen ?? '').isEmpty ? null : chosen;
    return FcMenu(
      actions: [
        // Nothing can take a choice back, so this is gone after the first one.
        if (value == null)
          FcAction(
            label: words.agentsEffortAuto,
            selected: true,
            onSelected: () {},
          ),
        for (final effort in efforts)
          FcAction(
            label: words.effort(effort),
            selected: effort == value,
            onSelected: () => onChosen(effort),
          ),
      ],
      builder: (context, open) => FcRow(
        icon: FcIcon.effort,
        title: words.pickEffort,
        value: value == null ? words.agentsEffortAuto : words.effort(value),
        trailing: const FcRowArrow.choice(),
        disclosure: false,
        onTap: open,
      ),
    );
  }
}

extension EffortWords on Words {
  /// The machines agree on these names. One that is new is shown as it is.
  String effort(String name) => switch (name) {
    'none' || 'off' => pickEffortNone,
    'minimal' => pickEffortMinimal,
    'low' => pickEffortLow,
    'medium' => pickEffortMedium,
    'high' => pickEffortHigh,
    'xhigh' => pickEffortXhigh,
    'max' => pickEffortMax,
    _ => name,
  };
}
