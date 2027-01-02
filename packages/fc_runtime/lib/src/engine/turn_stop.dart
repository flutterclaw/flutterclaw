import '../api/prompt.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import 'compaction_plan.dart' show cutBefore;
import 'texts.dart';

/// Why a turn stopped, for the results of the tools that were cut short.
String describeStop(StopReason reason) => switch (reason) {
  StopReason.user => 'The user stopped it.',
  StopReason.newMessage => 'The user sent a new message.',
  StopReason.shutdown => 'The app was closed.',
  StopReason.thermal => 'The phone was too hot.',
  StopReason.sessionDeleted => 'The conversation was deleted.',
  StopReason.timeLimit => timeIsOver,
};

/// Says in the conversation that a turn was stopped while a tool worked or
/// before it said anything. The model does not see this row, and clients that do
/// not know it show nothing. Without it the turn would look like one that still
/// runs. Returns its number, or null when the turn has ended with words.
int? markStopped(
  Kernel kernel, {
  required String sessionId,
  required String turnId,
}) {
  final messages = kernel.store.messages;
  final last = messages.ofTurn(sessionId, turnId).lastOrNull?.message;
  if (last?.role == 'assistant' && last!.toolCalls.isEmpty) return null;
  return messages.append(
    sessionId,
    MessageDraft(
      role: 'assistant',
      at: kernel.now,
      finish: 'interrupted',
      displayKind: DisplayKind.hidden,
      turnId: turnId,
    ),
  );
}

/// Tells the model behind everything else a stopped turn has stored that its
/// request is over. Without it the next message would follow the request as if
/// both had been asked for together, also when a tool had done a part of it.
///
/// It stands on the side of the user: models repeat what they seem to have said
/// themselves. [earlier] is the request when it is not right above any more.
void closeRequest(
  Kernel kernel, {
  required String sessionId,
  required String turnId,
  String? earlier,
}) => kernel.store.messages.append(
  sessionId,
  MessageDraft(
    role: 'user',
    at: kernel.now,
    text: earlier == null
        ? Nudge.stopped
        : Nudge.stoppedEarlier(cutBefore(earlier, 500)),
    displayKind: DisplayKind.hidden,
    turnId: turnId,
  ),
);
