import 'package:meta/meta.dart';

import 'asks.dart';
import 'chat.dart';
import 'files.dart';
import 'live_text.dart';
import 'trouble.dart';

part 'side_item.dart';

/// Everything a chat shows, from old to new. A new object for every change.
///
/// The words of a reply that is being written are not in it: they arrive in
/// [AgentReply.live] and [Thought.live], so that a token changes one text on the
/// screen and nothing else. Items that did not change stay identical objects
/// from one timeline to the next.
@immutable
final class Timeline {
  const Timeline({
    this.items = const [],
    this.hasOlder = false,
    this.isLoadingOlder = false,
    this.state = TimelineState.loading,
    this.trouble,
  });

  final List<TimelineItem> items;

  /// More can be loaded at the beginning.
  final bool hasOlder;
  final bool isLoadingOlder;
  final TimelineState state;

  /// Why it could not be loaded.
  final Trouble? trouble;
}

enum TimelineState {
  /// Nothing is known yet.
  loading,

  /// What this phone remembers. The machine has not answered yet.
  remembered,

  /// What the machine has.
  current,

  /// It could not be loaded and nothing is remembered.
  failed,

  /// The machine does not have this chat any more.
  gone,
}

/// One thing in a chat.
@immutable
sealed class TimelineItem {
  const TimelineItem({required this.id, this.at});

  /// Unique in the chat and stable: the same thing keeps its id when it is
  /// loaded again, when a message that was just written gets confirmed, and when
  /// a reply that was being written is complete.
  final String id;
  final DateTime? at;
}

/// Where a message of the user is on its way.
@immutable
sealed class SendState {
  const SendState();
}

/// The machine has it.
final class Sent extends SendState {
  const Sent();
}

/// On its way. [progress] is that of the files, between 0 and 1.
final class Sending extends SendState {
  const Sending({this.progress});

  final double? progress;
}

/// Kept on this phone until the machine can be reached.
final class WaitingForMachine extends SendState {
  const WaitingForMachine();
}

/// The machine has it and will start with it after what it does now.
final class Queued extends SendState {
  const Queued({this.isHeld = false});

  /// It does not start by itself, because the user stopped the agent.
  final bool isHeld;
}

/// It did not arrive, and nothing is tried any more until the user says so.
final class NotSent extends SendState {
  const NotSent(this.trouble, {this.mayHaveArrived = false});

  final Trouble trouble;

  /// It was handed over once and nobody knows what became of it. Trying again
  /// has no second effect, but the same text as a new message can.
  final bool mayHaveArrived;
}

/// The machine was interrupted while it worked on this message, and something
/// may have happened. The user decides whether to repeat it.
final class Uncertain extends SendState {
  const Uncertain();
}

/// Something the user, or another person in a group, wrote.
final class UserMessage extends TimelineItem {
  const UserMessage({
    required super.id,
    super.at,
    this.text = '',
    this.files = const [],
    this.send = const Sent(),
    this.author,
    this.origin,
    this.wasSteering = false,
    this.canEdit = false,
    this.rowId,
  });

  final String text;
  final List<ChatFile> files;
  final SendState send;

  /// Null when it was the owner in this app.
  final String? author;

  /// Where it was written, such as `telegram` or the name of a device, when that
  /// was not here.
  final String? origin;

  /// It was said while the agent worked, and changed what it did.
  final bool wasSteering;

  /// The chat can go back to this message.
  final bool canEdit;

  /// Number of its row on the machine.
  final int? rowId;
}

/// The answer to a message.
final class AgentReply extends TimelineItem {
  const AgentReply({
    required super.id,
    super.at,
    this.text = '',
    this.live,
    this.files = const [],
    this.end = ReplyEnd.complete,
    this.model,
    this.standsInFor,
    this.effort,
    this.footer,
    this.delivery,
    this.pictures = const [],
    this.rowId,
  });

  /// Markdown. While [live] is set, what had arrived when this object was made.
  final String text;

  /// The text while it is being written.
  final LiveText? live;
  final List<ChatFile> files;

  /// Only meaningful when it is not being written any more.
  final ReplyEnd end;

  /// What wrote it, if that is not the usual one of the chat.
  final String? model;

  /// Why [model] took the place of the usual one: `battery` when that is almost
  /// empty, `offline` without a network. A machine may name others.
  final String? standsInFor;

  /// How hard it was asked to think, such as `high`, when the words of the
  /// message asked for it.
  final String? effort;

  /// What the machine adds about how it was made, such as the model and the
  /// folder. The agent did not say it: not to be copied, shared or read aloud.
  final String? footer;

  /// Set when it was for a messenger too and is not there.
  final Undelivered? delivery;

  /// The addresses of pictures from the web in [text] that can be loaded without
  /// asking. The others could carry something private to their site.
  final List<String> pictures;
  final int? rowId;

  bool get isLive => live != null;
}

/// Why an answer is not in the messenger it was for.
@immutable
final class Undelivered {
  const Undelivered({required this.channel, required this.state, this.reason});

  /// Such as `whatsapp`.
  final String channel;
  final UndeliveredState state;

  /// In the words of the messenger or the machine.
  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is Undelivered &&
      other.channel == channel &&
      other.state == state &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(channel, state, reason);
}

enum UndeliveredState {
  /// The messenger is not connected. It is sent later.
  waiting,

  /// It was not sent, and will not be.
  failed,

  /// Nobody knows. It is not sent again by itself.
  unknown,
}

enum ReplyEnd {
  complete,

  /// The user stopped it.
  stopped,

  /// Something broke. A [ChatFailure] follows.
  failed,

  /// The model ran out of room.
  cut,
}

/// What the agent did between a message and its answer.
final class Work extends TimelineItem {
  const Work({
    required super.id,
    super.at,
    this.entries = const [],
    this.isRunning = false,
    this.duration,
    this.waitsFor,
  });

  final List<WorkEntry> entries;
  final bool isRunning;

  /// Of work that has ended. Null when unknown.
  final Duration? duration;

  /// What keeps it from going on, when that is not the agent itself.
  final WorkPause? waitsFor;
}

enum WorkPauseReason {
  /// The user has to answer something.
  user,

  /// The provider of the model is overloaded or does not answer.
  provider,

  /// The user, or everybody, has asked the provider too much for now.
  limit,

  /// The machine of the agent is offline.
  network,

  /// The phone that the agent lives on does not let it work right now.
  phone,

  /// The conversation is being summarized to make room.
  compaction,
}

@immutable
final class WorkPause {
  const WorkPause(this.reason, {this.until});

  final WorkPauseReason reason;

  /// When it is tried again, if that is known.
  final DateTime? until;
}

@immutable
sealed class WorkEntry {
  const WorkEntry({required this.id});

  /// Unique in the chat and stable.
  final String id;
}

enum StepState {
  /// The model is still writing down what it wants.
  preparing,
  running,
  done,
  failed,

  /// It did not run: refused, or the agent was stopped before.
  skipped,
}

/// One use of a tool.
final class ToolStep extends WorkEntry {
  const ToolStep({
    required super.id,
    required this.tool,
    this.arguments = const {},
    this.target,
    this.label,
    this.state = StepState.done,
    this.startedAt,
    this.duration,
    this.progress,
    this.message,
    this.summary,
    this.output,
    this.isOutputCut = false,
    this.diff,
    this.files = const [],
    this.place,
    this.isParallel = false,
  });

  /// Its name on the machine, such as `write_file`.
  final String tool;
  final Map<String, Object?> arguments;

  /// What it is about in short, as the machine says: a path, an address, a
  /// command.
  final String? target;

  /// What it does in words, if the machine says so.
  final String? label;
  final StepState state;
  final DateTime? startedAt;
  final Duration? duration;

  /// Between 0 and 1.
  final double? progress;

  /// What it reports while it runs.
  final String? message;

  /// What came out, in one line.
  final String? summary;

  /// What came out, for people who want to see it.
  final String? output;

  /// [output] is not everything.
  final bool isOutputCut;
  final String? diff;

  /// Pictures and files it made.
  final List<ChatFile> files;

  /// The device it ran on, if that is not the machine.
  final String? place;

  /// It ran at the same time as the one before.
  final bool isParallel;
}

/// What the model thought.
final class Thought extends WorkEntry {
  const Thought({required super.id, this.text = '', this.live, this.duration});

  final String text;

  /// The text while it is being written.
  final LiveText? live;
  final Duration? duration;
}

/// Something the agent said before it went on working.
final class Interim extends WorkEntry {
  const Interim({required super.id, required this.text});

  final String text;
}

/// Another agent that works on a part of the task.
final class Helper extends WorkEntry {
  const Helper({
    required super.id,
    required this.goal,
    this.state = StepState.running,
    this.activity,
    this.summary,
    this.stepCount,
    this.duration,
    this.chatId,
  });

  final String goal;
  final StepState state;

  /// What it does now.
  final String? activity;
  final String? summary;
  final int? stepCount;
  final Duration? duration;

  /// Its own chat, if it can be opened.
  final String? chatId;
}

/// The to-do list of the agent. There is at most one, which moves to where it was
/// changed last.
final class TodoList extends TimelineItem {
  const TodoList({required super.id, super.at, required this.entries});

  final List<TodoEntry> entries;
}

enum TodoState { open, active, done, cancelled }

@immutable
final class TodoEntry {
  const TodoEntry({required this.text, this.state = TodoState.open});

  final String text;
  final TodoState state;
}

/// A question or a request, in the place where it came up. It stays after it was
/// answered.
final class AskItem extends TimelineItem {
  const AskItem({
    required super.id,
    super.at,
    required this.ask,
    this.state = const AskOpen(),
  });

  final Ask ask;
  final AskState state;
}

@immutable
sealed class AskState {
  const AskState();
}

final class AskOpen extends AskState {
  const AskOpen();
}

/// The machine has not confirmed the answer yet.
final class AskAnswering extends AskState {
  const AskAnswering({this.choice});

  final ApprovalChoice? choice;
}

final class AskAnswered extends AskState {
  const AskAnswered({this.choice, this.answers, this.by, this.at});

  /// For an [ApprovalAsk]. Null when the machine does not say.
  final ApprovalChoice? choice;

  /// For a [QuestionAsk]; without those to secret questions. Null when the user
  /// skipped it, or when nobody knows them.
  final Map<String, List<String>>? answers;

  /// Who answered, when that was somebody else. Empty when nobody knows who.
  final String? by;
  final DateTime? at;
}

/// Nobody answered in time, or the agent does not need it any more.
final class AskOver extends AskState {
  const AskOver({this.wasWithdrawn = false});

  final bool wasWithdrawn;
}

/// Why a turn ended without an answer.
final class ChatFailure extends TimelineItem {
  const ChatFailure({
    required super.id,
    super.at,
    required this.kind,
    this.detail,
    this.provider,
    this.model,
    this.retryAt,
    this.canContinue = false,
    this.canRetry = true,
  });

  final FailureKind kind;

  /// What the machine or the provider said, in English.
  final String? detail;
  final String? provider;
  final String? model;

  /// When trying again makes sense.
  final DateTime? retryAt;

  /// The agent can go on where it stopped.
  final bool canContinue;

  /// The message can be sent again without doing anything twice.
  final bool canRetry;
}

/// Each has a remedy of its own in the app.
enum FailureKind {
  /// No account is connected.
  noAccount,

  /// The key or the sign-in is not accepted.
  accountRefused,

  /// There is no money left.
  noCredit,

  /// A limit was reached; it ends by itself.
  rateLimited,
  overloaded,

  /// The model does not exist or this account may not use it.
  modelUnavailable,

  /// The conversation does not fit any more.
  tooLong,

  /// The provider does not want to answer this.
  refused,

  /// The machine has no network, or the provider cannot be reached.
  noConnection,
  timeout,

  /// It did as many steps as it may.
  stepLimit,

  /// The program ended in the middle.
  interrupted,
  other,
}

enum NoticeKind {
  /// Older messages were replaced with a summary.
  compacted,

  /// The chat went back to an earlier message.
  rewound,

  /// Another model answers from here on. [ChatNotice.text] is its name.
  modelChanged,

  /// What a command said.
  commandOutput,

  /// Anything else the machine wants to say.
  message,

  /// Something the machine wants to warn about.
  warning,
}

/// A line that nobody said.
final class ChatNotice extends TimelineItem {
  const ChatNotice({
    required super.id,
    super.at,
    required this.kind,
    this.text = '',
    this.chatId,
  });

  final NoticeKind kind;

  /// The chat of the same agent that it leads to.
  final String? chatId;

  /// Markdown, for those kinds that have a text. Of [NoticeKind.compacted] it is
  /// the summary, or empty when the machine keeps that to itself.
  final String text;
}
