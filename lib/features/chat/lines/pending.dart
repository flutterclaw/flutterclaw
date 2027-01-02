import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;

/// What goes on around the message field: messages that wait for their turn,
/// helpers at work, and a question that can be answered by writing.
@immutable
final class Pending {
  /// [asks] are those of the chat that are open.
  factory Pending.of(Timeline timeline, List<Ask> asks) {
    final queued = <UserMessage>[];
    var helpers = const <Helper>[];
    var madeRoutine = false;
    final open = {for (final ask in asks) ask.id: ask};
    for (final item in timeline.items) {
      switch (item) {
        case UserMessage(send: Queued()):
          queued.add(item);
        case UserMessage():
          madeRoutine = false;
        case Work(:final entries, :final isRunning):
          madeRoutine |= entries.any(_makesRoutine);
          if (isRunning) {
            helpers = [
              for (final entry in entries)
                if (entry is Helper && entry.state == StepState.running) entry,
            ];
          }
        case AskItem(:final ask, state: AskOpen()):
          open[ask.id] = ask;
        case AskItem(:final ask):
          open.remove(ask.id);
        case AgentReply() ||
            TodoList() ||
            ChatFailure() ||
            ChatNotice() ||
            SideItem():
          break;
      }
    }
    final questions = [
      for (final ask in open.values)
        if (ask is QuestionAsk &&
            // What is written there may be seen by others.
            !ask.questions.any((question) => question.isSecret))
          ask,
    ];
    return Pending._(
      queued: queued,
      isHeld: queued.any(
        (message) => switch (message.send) {
          Queued(:final isHeld) => isHeld,
          _ => false,
        },
      ),
      helpers: helpers,
      madeRoutine: madeRoutine,
      questions: questions,
      question: switch (questions) {
        [final ask]
            when open.length == 1 &&
                ask.questions.length == 1 &&
                ask.questions.single.allowsOther =>
          ask,
        _ => null,
      },
    );
  }

  const Pending._({
    required this.queued,
    required this.isHeld,
    required this.helpers,
    required this.madeRoutine,
    required this.questions,
    required this.question,
  });

  /// The machine has them and will start with them later.
  final List<UserMessage> queued;

  /// [queued] waits for the user, who has stopped the agent.
  final bool isHeld;

  /// Other agents that work for this one right now.
  final List<Helper> helpers;

  /// Whether the agent has made a routine since the user wrote last, whose results
  /// come to this phone.
  final bool madeRoutine;

  /// What the agent wants to know. It hears nothing else before these are
  /// answered or skipped. Without those for a secret.
  final List<QuestionAsk> questions;

  /// The only thing that is asked, if an answer in words is good enough.
  final QuestionAsk? question;

  @override
  bool operator ==(Object other) =>
      other is Pending &&
      other.isHeld == isHeld &&
      other.madeRoutine == madeRoutine &&
      other.question == question &&
      listEquals(other.questions, questions) &&
      listEquals(other.queued, queued) &&
      listEquals(other.helpers, helpers);

  @override
  int get hashCode =>
      Object.hash(isHeld, madeRoutine, question, queued.length, helpers.length);
}

bool _makesRoutine(WorkEntry entry) => switch (entry) {
  ToolStep(
    tool: 'cronjob_manage',
    state: StepState.done,
    arguments: {'action': 'create'} && final arguments,
  ) =>
    switch (arguments['deliver']) {
      null || '' || 'local' => true,
      // It goes to a messenger, which tells of it.
      _ => false,
    },
  _ => false,
};
