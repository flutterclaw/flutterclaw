import 'package:fc_llm/fc_llm.dart';

import '../api/model_trouble.dart';
import '../api/session.dart';
import 'texts.dart';

/// Why a subagent that is done ended as it did, for the agent that gave it the
/// task. [said] are the messages of the task. Null when it simply did its work.
/// The agent itself may have stopped it, unless [isNews] to it.
///
/// The words are ours: what a provider says about an error may hold anything.
String? subagentEnding(
  String status,
  List<MessageRecord> said, {
  required bool wasOutOfTime,
  required bool isNews,
}) {
  final last = said.lastOrNull;
  if (last?.displayKind == DisplayKind.failedTurn) {
    final failure = LlmFailure.values.asNameMap()[last!.displayData['failure']];
    return [
      troubleForModel(last),
      if (needsUser(failure))
        'It fails again in the same way: give the task to another model, or '
            'tell the user what they can do.',
    ].join(' ');
  }
  return switch (status) {
    'completed' when said.any((message) => _isLimit(message, last)) =>
      'It used up its steps, so the work may be incomplete.',
    'interrupted' when wasOutOfTime => isNews ? null : timeIsOver,
    'interrupted' when !isNews => 'It was stopped before it was done.',
    'interrupted' =>
      'The user stopped it. That is a decision and not a failure: do not start '
          'it again unless they ask for it.',
    _ => null,
  };
}

bool _isLimit(MessageRecord message, MessageRecord? last) =>
    message.turnId == last?.turnId &&
    message.displayKind == DisplayKind.hidden &&
    message.text == Nudge.callLimit;
