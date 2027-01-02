import 'package:fc_llm/fc_llm.dart';

import 'turn.dart';

/// What the turn does after a model call.
sealed class Step {
  const Step();
}

/// Call the model again; the history says why.
final class StepAgain extends Step {
  const StepAgain();
}

/// The answer is stored and asks for tools.
final class StepTools extends Step {
  const StepTools(this.calls);

  final List<ToolCallPart> calls;
}

/// The model is done.
final class StepFinal extends Step {
  const StepFinal({
    required this.text,
    String? came,
    this.reasoning = '',
    this.answer,
    this.storedRowId,
  }) : came = came ?? text;

  /// Text of this call. What was shown before it is in [Turn.shown].
  final String text;

  /// What the model wrote, see `CallResult.came`.
  final String came;
  final String reasoning;

  /// Null when the answer is stored already.
  final LlmCompleted? answer;

  /// Set when an earlier segment turned out to be the reply. [text] is then the
  /// whole of it.
  final int? storedRowId;
}
