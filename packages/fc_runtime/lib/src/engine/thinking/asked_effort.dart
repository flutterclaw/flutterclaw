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
  return nearestEffort(switch (asked) {
    ThinkingAsked.none => ReasoningEffort.none,
    ThinkingAsked.harder => _above(turn.chosenEffort),
    ThinkingAsked.hardest => ReasoningEffort.max,
  }, info.efforts);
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

/// High, or one step above [chosen] when that is as high already.
ReasoningEffort _above(ReasoningEffort? chosen) {
  if (chosen == null || chosen.index < ReasoningEffort.high.index) {
    return ReasoningEffort.high;
  }
  const all = ReasoningEffort.values;
  return chosen == all.last ? chosen : all[chosen.index + 1];
}
