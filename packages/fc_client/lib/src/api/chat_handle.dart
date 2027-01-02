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
    this.modelProvider,
    this.modelName,
    this.effort,
    this.contextUsed,
    this.contextLimit,
    this.contextSummaryAt,
    this.isRunning = false,
    this.runningSince,
    this.isReadOnly = false,
    this.messenger,
    this.isShared = false,
    this.continuesIn,
    this.summary,
  });

  final AgentSummary agent;

  /// Null until the machine knows the chat.
  final ChatRef? ref;
  final String? title;
  final String? modelId;

  /// Of which account the model is. Null when the machine does not say it.
  final String? modelProvider;
  final String? modelName;

  /// How hard the model thinks. Null or empty when nobody has chosen that.
  final String? effort;

  /// Tokens. Null when unknown.
  final int? contextUsed;
  final int? contextLimit;

  /// Where the machine summarizes the older messages by itself, when it says so.
  final int? contextSummaryAt;

  /// How near that is, or the end of what the model can take in, from 0 to 1.
  /// Null when unknown.
  double? get fullness => switch ((
    contextUsed,
    contextSummaryAt ?? contextLimit,
  )) {
    (final int used, final int most) when most > 0 => (used / most).clamp(0, 1),
    _ => null,
  };

  /// The agent works at this moment.
  final bool isRunning;
  final DateTime? runningSince;

  /// The chat belongs to a messenger or a routine and cannot be answered here.
  final bool isReadOnly;

  /// The chat of a messenger that this one is, when an answer can also go
  /// there. Null for all others.
  final MessengerChat? messenger;

  /// The user chose that the answers to what is written here also go to
  /// [messenger]. Remembered for each chat, and false until then.
  final bool isShared;

  /// The chat in which the last thing that was written here is answered. Null
  /// when that is this one.
  final ChatRef? continuesIn;

  /// The chat as the lists show it: where it was begun, when it was used last,
  /// whether it is pinned or in the archive. Null while the machine has not said
  /// that, and before it knows the chat.
  final ChatSummary? summary;

  ChatDetails withSummary(ChatSummary? summary) => ChatDetails(
    agent: agent,
    ref: ref,
    title: title,
    modelId: modelId,
    modelProvider: modelProvider,
    modelName: modelName,
    effort: effort,
    contextUsed: contextUsed,
    contextLimit: contextLimit,
    contextSummaryAt: contextSummaryAt,
    isRunning: isRunning,
    runningSince: runningSince,
    isReadOnly: isReadOnly,
    messenger: messenger,
    isShared: isShared,
    continuesIn: continuesIn,
    summary: summary,
  );
}

/// A chat of the agent with others in a messenger.
@immutable
final class MessengerChat {
  const MessengerChat({required this.channel, this.name, this.isGroup = false});

  /// Such as `whatsapp`.
  final String channel;

  /// Of the person or the group, in their own words.
  final String? name;
  final bool isGroup;

  @override
  bool operator ==(Object other) =>
      other is MessengerChat &&
      other.channel == channel &&
      other.name == name &&
      other.isGroup == isGroup;

  @override
  int get hashCode => Object.hash(channel, name, isGroup);
}

/// What the user typed and chose.
@immutable
final class ChatMessage {
  const ChatMessage({
    this.text = '',
    this.files = const [],
    this.isShared = false,
  });

  final String text;
  final List<ChatFile> files;

  /// The answer also goes to the messenger the chat belongs to. Only what the
  /// user has written with this choice before their eyes is sent with it:
  /// others read the answer.
  final bool isShared;

  bool get isEmpty => text.trim().isEmpty && files.isEmpty;

  /// The same message with another [isShared].
  ChatMessage sharedAs({required bool isShared}) =>
      ChatMessage(text: text, files: files, isShared: isShared);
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

  /// Chooses where the answers go to what is written from now on, see
  /// [ChatDetails.isShared]. It changes no message: each has its own
  /// [ChatMessage.isShared]. Does nothing without a [ChatDetails.messenger].
  void setShared({required bool isShared});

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

  /// Gives the chat another model. Throws a [Trouble] with a question if the user
  /// has to agree first. The same model once more then means yes, unless
  /// [keepModel] came between.
  Future<void> setModel(ModelOption model);

  /// The user said no to the question of [setModel], or never saw it. The next
  /// choice of that model asks again.
  void keepModel();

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
