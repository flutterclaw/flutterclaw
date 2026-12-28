import 'package:meta/meta.dart';

import 'agents.dart';
import 'asks.dart';
import 'chat.dart';
import 'files.dart';
import 'live.dart';
import 'models.dart';
import 'timeline.dart';
import 'trouble.dart';

/// The facts about a chat that are not part of the conversation.
@immutable
final class ChatDetails {
  const ChatDetails({
    required this.agent,
    this.ref,
    this.title,
    this.modelId,
    this.modelName,
    this.effort,
    this.contextUsed,
    this.contextLimit,
    this.isRunning = false,
    this.runningSince,
    this.isReadOnly = false,
    this.summary,
  });

  final AgentSummary agent;

  /// Null until the machine knows the chat.
  final ChatRef? ref;
  final String? title;
  final String? modelId;
  final String? modelName;
  final String? effort;

  /// Tokens. Null when unknown.
  final int? contextUsed;
  final int? contextLimit;

  /// The agent works at this moment.
  final bool isRunning;
  final DateTime? runningSince;

  /// The chat belongs to a messenger or a routine and cannot be answered here.
  final bool isReadOnly;

  /// The chat as the lists show it: where it was begun, when it was used last,
  /// whether it is pinned or in the archive. Null while the machine has not said
  /// that, and before it knows the chat.
  final ChatSummary? summary;

  ChatDetails withSummary(ChatSummary? summary) => ChatDetails(
    agent: agent,
    ref: ref,
    title: title,
    modelId: modelId,
    modelName: modelName,
    effort: effort,
    contextUsed: contextUsed,
    contextLimit: contextLimit,
    isRunning: isRunning,
    runningSince: runningSince,
    isReadOnly: isReadOnly,
    summary: summary,
  );
}

/// What the user typed and chose.
@immutable
final class ChatMessage {
  const ChatMessage({this.text = '', this.files = const []});

  final String text;
  final List<ChatFile> files;

  bool get isEmpty => text.trim().isEmpty && files.isEmpty;
}

enum SendMode {
  /// Speaks to the agent while it works, or starts a turn.
  now,

  /// Waits for the end of the current turn.
  afterThis,
}

/// What a command wants from the app.
@immutable
sealed class CommandReply {
  const CommandReply();
}

/// Nothing: what there is to see is in the timeline.
final class CommandDone extends CommandReply {
  const CommandDone();
}

/// Another chat goes on from here.
final class CommandOpensChat extends CommandReply {
  const CommandOpensChat(this.chat);

  final ChatRef chat;
}

/// The text belongs into the composer, to be finished by the user.
final class CommandFillsComposer extends CommandReply {
  const CommandFillsComposer(this.text);

  final String text;
}

/// An open chat.
///
/// Methods that change something throw a [Trouble] when the machine refuses or
/// cannot be reached. [send] never throws: what happens to a message is shown at
/// the message.
abstract interface class ChatHandle {
  Live<Timeline> get timeline;

  Live<ChatDetails> get details;

  /// What the user has typed but not sent. Survives the end of the app.
  Live<ChatMessage> get draft;

  /// Remembers [message] as the draft.
  void saveDraft(ChatMessage message);

  /// Whether the chat is on the screen. The machine is watched closely then, and
  /// the chat counts as read.
  set isVisible(bool value);

  /// Loads older messages. Calls while it is loading do nothing.
  Future<void> loadOlder();

  /// Reads the rest of the output of the step [stepId], if it is cut and the
  /// machine gives more. The timeline shows it then.
  Future<void> readOutput(String stepId);

  /// Loads the chat again after it failed.
  void retry();

  /// Puts [message] at the end of the timeline at once and sends it as soon as
  /// that is possible, also after a restart of the app. It is sent exactly once
  /// even if the connection breaks at the worst moment. Clears the draft.
  ///
  /// Returns the id of the item.
  String send(ChatMessage message, {SendMode mode = SendMode.now});

  /// Tries a message again whose state is [NotSent] or [Uncertain].
  void resend(String itemId);

  /// Takes back a message that the machine has not started with, and returns it.
  /// Null when it is too late. A message that is [NotSent] can always be taken
  /// back, also when it may have arrived.
  Future<ChatMessage?> takeBack(String itemId);

  /// Starts with a queued message now and stops what runs.
  Future<void> sendNow(String itemId);

  /// Stops the agent. Queued messages wait until the user goes on.
  Future<void> stop();

  /// Goes on after [stop], or after a [ChatFailure] with `canContinue`.
  Future<void> goOn();

  /// Goes back to before the message [itemId], which is then said differently.
  /// Everything after it disappears from the chat.
  Future<void> edit(String itemId, ChatMessage message);

  /// Asks for another answer to the last message.
  Future<void> regenerate();

  /// Starts a new chat that shares everything up to [itemId].
  Future<ChatRef> branch(String itemId);

  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice);

  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  );

  Future<void> setModel(ModelOption model);

  Future<void> setEffort(String effort);

  /// Replaces old messages with a summary.
  Future<void> compact();

  /// Commands that can be used here.
  Future<List<CommandOption>> commands();

  /// Runs a line that starts with a slash.
  Future<CommandReply> run(String line);

  /// Texts the user could send next. Empty most of the time.
  Live<List<String>> get suggestions;

  /// Lets go of the chat. What was sent is still delivered.
  void close();
}
