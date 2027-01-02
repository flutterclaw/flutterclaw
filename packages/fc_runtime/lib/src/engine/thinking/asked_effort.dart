import 'package:fc_llm/fc_llm.dart';

import '../../api/principal.dart';
import '../turn.dart';
import 'thinking_words.dart';

/// What the words of the message of [turn] make of the effort, as far as the
/// model [info] can. Null when they ask for nothing, when they are not the
/// owner's, or when the model has no say in how long it thinks.
///
/// More is never less than what the user has set; only "don't think" goes
/// below that.
ReasoningEffort? askedEffort(Turn turn, ModelInfo info) {
  if (info.efforts.isEmpty || !_isFromOwner(turn)) return null;
  final row = turn.kernel.store.messages.find(
    turn.sessionId,
    turn.userMessageId,
  );
  // The row has what was spoken, too.
  final asked = row == null ? null : thinkingAsked(row.text);
  if (asked == null) return null;
  return switch (asked) {
    ThinkingAsked.none => nearestEffort(ReasoningEffort.none, info.efforts),
    ThinkingAsked.harder => _harder(info, turn.chosenEffort),
    ThinkingAsked.hardest => nearestEffort(ReasoningEffort.max, info.efforts),
  };
}

/// The owner in the app, in a program they signed in, or in a messenger. What
/// others and routines write is data.
bool _isFromOwner(Turn turn) =>
    !turn.prompt.isHidden &&
    (turn.by.canApprove || turn.by.isOwnerInGroup) &&
    switch (turn.by.rulesOf) {
      Surface.app || Surface.client || Surface.directMessage => true,
      _ => false,
    };

/// High, or one step above what the model does now when that is as high
/// already. [chosen] is what the user has set.
ReasoningEffort? _harder(ModelInfo info, ReasoningEffort? chosen) {
  final now =
      askedOf(info, chosen) ?? info.defaultEffort ?? ReasoningEffort.medium;
  final harder = [
    for (final level in ReasoningEffort.values)
      if (level.index > now.index && info.efforts.contains(level)) level,
  ];
  if (harder.isEmpty) return nearestEffort(now, info.efforts);
  return harder.firstWhere(
    (level) => level.index >= ReasoningEffort.high.index,
    orElse: () => harder.last,
  );
}
