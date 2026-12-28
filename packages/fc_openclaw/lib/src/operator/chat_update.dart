import '../models/chat_message.dart';
import 'run_state.dart';

/// Something a chat screen has to show.
sealed class ChatUpdate {
  const ChatUpdate();
}

/// Replace everything shown: the chat was opened, reset, or the connection was
/// interrupted and events may be missing. The updates that follow bring back
/// the run that goes on, if any.
final class ChatLoaded extends ChatUpdate {
  const ChatLoaded(this.history);

  final ChatHistory history;
}

/// The transcript has a new entry. It can repeat what a run has already shown;
/// match it by the run's id.
final class ChatMessageAdded extends ChatUpdate {
  const ChatMessageAdded(this.message);

  final ChatMessage message;
}

/// An entry of the transcript is not what it was. It keeps its id and its place.
final class ChatMessageChanged extends ChatUpdate {
  const ChatMessageChanged(this.message);

  final ChatMessage message;
}

/// A run went on.
sealed class ChatRunUpdate extends ChatUpdate {
  const ChatRunUpdate(this.run);

  final RunState run;
}

/// A run began, reached another stage, or waits for something.
final class ChatRunStatus extends ChatRunUpdate {
  const ChatRunStatus(super.run);
}

/// More of the answer.
final class ChatRunText extends ChatRunUpdate {
  const ChatRunText(super.run, {required this.appended});

  /// What to append to the text shown, or null to show the run's text anew.
  final String? appended;
}

/// More of the model's reasoning.
final class ChatRunThinking extends ChatRunUpdate {
  const ChatRunThinking(super.run, {required this.appended});

  /// What to append to the last stretch shown, or null to show the run's
  /// reasoning anew.
  final String? appended;
}

/// A tool call started, went on or ended.
final class ChatRunTool extends ChatRunUpdate {
  const ChatRunTool(super.run, this.tool);

  final ToolState tool;
}

/// The run is over: its `outcome` is set, and its text is the final one, which
/// can be longer than what was appended.
final class ChatRunEnded extends ChatRunUpdate {
  const ChatRunEnded(super.run);
}
