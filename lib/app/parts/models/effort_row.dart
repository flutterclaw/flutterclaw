import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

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
  final String? chosen;
  final ValueChanged<String> onChosen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final value = efforts.contains(chosen)
        ? chosen!
        : efforts.contains('medium')
        ? 'medium'
        : efforts.first;
    return FcMenu(
      actions: [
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
        value: words.effort(value),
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
