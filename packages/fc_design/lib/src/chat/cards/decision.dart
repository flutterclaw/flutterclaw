import 'package:flutter/foundation.dart';

enum FcDecisionPhase { waiting, sending, answered, expired, offline }

/// Where the answer of the user to a card is.
@immutable
final class FcDecision {
  /// The user can answer.
  const FcDecision.waiting()
    : phase = FcDecisionPhase.waiting,
      answer = null,
      text = null,
      positive = true;

  /// The machine has not confirmed the answer yet. The button of [answer] shows
  /// that: [allow], [deny], [once] or the id of an option.
  const FcDecision.sending(String this.answer)
    : phase = FcDecisionPhase.sending,
      text = null,
      positive = true;

  /// "You allowed it · 14:02", or "Allowed on Studio Mac" if it was somebody else.
  const FcDecision.answered(String this.text, {this.positive = true})
    : phase = FcDecisionPhase.answered,
      answer = null;

  /// "Not run. Nobody answered in time."
  const FcDecision.expired(String this.text)
    : phase = FcDecisionPhase.expired,
      answer = null,
      positive = false;

  /// The machine cannot be reached. The buttons wait, and no answer is kept for
  /// later: a late "allow" is dangerous.
  const FcDecision.offline(String this.text)
    : phase = FcDecisionPhase.offline,
      answer = null,
      positive = false;

  static const allow = 'allow';
  static const deny = 'deny';
  static const once = 'once';

  final FcDecisionPhase phase;
  final String? answer;
  final String? text;

  /// Whether what was asked for has been allowed.
  final bool positive;

  bool get isOver =>
      phase == FcDecisionPhase.answered || phase == FcDecisionPhase.expired;
}
