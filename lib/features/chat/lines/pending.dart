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
    final open = {for (final ask in asks) ask.id: ask};
    for (final item in timeline.items) {
      switch (item) {
        case UserMessage(send: Queued()):
          queued.add(item);
        case Work(isRunning: true, :final entries):
          helpers = [
            for (final entry in entries)
              if (entry is Helper && entry.state == StepState.running) entry,
          ];
        case AskItem(:final ask, state: AskOpen()):
          open[ask.id] = ask;
        case AskItem(:final ask):
          open.remove(ask.id);
        case UserMessage() ||
            AgentReply() ||
            Work() ||
            TodoList() ||
            ChatFailure() ||
            ChatNotice() ||
            SideItem():
          break;
      }
    }
    return Pending._(
      queued: queued,
      isHeld: queued.any(
        (message) => switch (message.send) {
          Queued(:final isHeld) => isHeld,
          _ => false,
        },
      ),
      helpers: helpers,
      question: switch (open.values.toList()) {
        [final QuestionAsk ask]
            when ask.questions.length == 1 &&
                ask.questions.single.allowsOther &&
                // What is written there may be seen by others.
                !ask.questions.single.isSecret =>
          ask,
        _ => null,
      },
    );
  }

  const Pending._({
    required this.queued,
    required this.isHeld,
    required this.helpers,
    required this.question,
  });

  /// The machine has them and will start with them later.
  final List<UserMessage> queued;

  /// [queued] waits for the user, who has stopped the agent.
  final bool isHeld;

  /// Other agents that work for this one right now.
  final List<Helper> helpers;

  /// The only thing that is asked, if an answer in words is good enough.
  final QuestionAsk? question;

  @override
  bool operator ==(Object other) =>
      other is Pending &&
      other.isHeld == isHeld &&
      other.question == question &&
      listEquals(other.queued, queued) &&
      listEquals(other.helpers, helpers);

  @override
  int get hashCode =>
      Object.hash(isHeld, question, queued.length, helpers.length);
}
