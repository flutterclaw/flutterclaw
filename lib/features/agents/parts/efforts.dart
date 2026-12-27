import 'package:fc_client/fc_client.dart' show ModelOption;
import 'package:fc_llm/fc_llm.dart' show ReasoningEffort;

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
