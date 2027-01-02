import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'interaction.dart';
import 'prompt.dart';
import 'session.dart';
import 'stand_in.dart';
import 'tool.dart';

/// Something that happened in the runtime.
///
/// Events are delivered synchronously and in order on one broadcast stream.
/// [cursor] increases by one per event for as long as the process lives. The
/// gateway numbers events per session for its own clients.
///
/// The order within a turn is: [SessionStateChanged] (queued), the same again
/// (started), [TurnStarted], then text, reasoning, tools and prompts as they
/// come, exactly one [TurnCompleted], and [SessionStateChanged] (idle).
@immutable
sealed class RuntimeEvent {
  const RuntimeEvent({
    required this.cursor,
    required this.at,
    required this.agentId,
    this.sessionId,
  });

  final int cursor;
  final DateTime at;
  final String agentId;

  /// Null for events about the runtime as a whole.
  final String? sessionId;
}

/// An event of a running turn.
@immutable
sealed class TurnEvent extends RuntimeEvent {
  const TurnEvent({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.turnId,
    required this.admissionId,
    required this.generation,
  });

  @override
  String get sessionId => super.sessionId!;

  final String turnId;
  final String admissionId;
  final int generation;
}

/// The queue or the running state of a session changed.
///
/// Also sent when messages were stored outside of a turn: an import, or what a
/// turn that was cut off had written, once somebody decided that it ends or goes
/// on. A client that shows the conversation then reads its latest messages
/// again.
final class SessionStateChanged extends RuntimeEvent {
  const SessionStateChanged({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.session,
    required this.pending,
    required this.queueHeld,
  });

  final SessionRecord session;
  final List<Admission> pending;
  final bool queueHeld;
}

final class SessionCreated extends RuntimeEvent {
  const SessionCreated({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.session,
    this.replaces,
  });

  final SessionRecord session;

  /// The session it takes the place of after a reset. A [SessionMutated] of that
  /// one follows.
  final String? replaces;
}

/// A mutation was applied.
final class SessionMutated extends RuntimeEvent {
  const SessionMutated({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.receipt,
    this.session,
  });

  final MutationReceipt receipt;

  /// The session after the change; null if it was deleted.
  final SessionRecord? session;
}

/// The runtime gave a session a title.
final class SessionTitled extends RuntimeEvent {
  const SessionTitled({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.title,
  });

  final String title;
}

final class TurnStarted extends TurnEvent {
  const TurnStarted({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.submissionId,
    required this.text,
    required this.attachments,
    required this.isHidden,
    this.userMessageId,
    this.modelCalls = 0,
  });

  final String submissionId;
  final String text;
  final List<Attachment> attachments;
  final bool isHidden;
  final int? userMessageId;

  /// How often the model has answered in this turn already. More than zero when
  /// the turn goes on after the app was closed.
  final int modelCalls;
}

/// Replaces the status line of the turn. An empty text clears it.
final class TurnStatusChanged extends TurnEvent {
  const TurnStatusChanged({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.kind,
    required this.text,
    this.until,
  });

  /// `thinking`, `retrying`, `limited`, `fallback`, `compacting`,
  /// `waiting_network`…
  final String kind;

  /// In English, for clients without a translation of [kind].
  final String text;

  /// When it goes on, if that is known.
  final DateTime? until;
}

/// A stored message is not what it was, because what the author said in a voice
/// note became part of its text, or it is a note to the turn that the agent has
/// read just now, or the messenger it is for does not have it, see
/// `answer_fate.dart`. A client that shows the conversation reads it again.
final class MessageRevised extends TurnEvent {
  const MessageRevised({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.messageId,
  });

  final int messageId;
}

/// Text to append.
///
/// The visible reply is a list of segments separated by tool calls. [offset] is
/// the position in the segment in UTF-16 code units, which is what Dart and
/// JavaScript use, so a client can drop a chunk it already has. A turn that goes
/// on after a restart counts on from the segments it had stored.
final class TextStreamed extends TurnEvent {
  const TextStreamed({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.text,
    required this.segment,
    required this.offset,
  });

  final String text;
  final int segment;
  final int offset;
}

/// A segment is final because a tool call follows it.
final class SegmentSealed extends TurnEvent {
  const SegmentSealed({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.segment,
    required this.text,
    this.isBeforeChores = false,
  });

  final int segment;
  final String text;

  /// Only housekeeping follows, such as writing to memory, so this text may
  /// turn out to be the reply: see [TurnCompleted.repeatsSegment].
  final bool isBeforeChores;
}

/// Reasoning to append.
final class ReasoningStreamed extends TurnEvent {
  const ReasoningStreamed({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.text,
  });

  final String text;
}

/// The model is writing a call to [toolName].
final class ToolCallDrafted extends TurnEvent {
  const ToolCallDrafted({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.toolName,
  });

  final String toolName;
}

final class ToolStarted extends TurnEvent {
  const ToolStarted({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.callId,
    required this.toolName,
    required this.arguments,
    required this.summary,
  });

  final String callId;
  final String toolName;
  final JsonMap arguments;

  /// One line about the call, at most 80 characters.
  final String summary;
}

final class ToolProgressed extends TurnEvent {
  const ToolProgressed({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.callId,
    required this.toolName,
    required this.progress,
  });

  final String callId;
  final String toolName;
  final ToolProgress progress;
}

final class ToolCompleted extends TurnEvent {
  const ToolCompleted({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.callId,
    required this.toolName,
    required this.arguments,
    required this.result,
    required this.duration,
    this.messageId,
  });

  final String callId;
  final String toolName;
  final JsonMap arguments;
  final ToolResult result;
  final Duration duration;
  final int? messageId;
}

final class TodosChanged extends TurnEvent {
  const TodosChanged({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.todos,
    required this.revision,
  });

  final List<TodoItem> todos;
  final int revision;
}

/// Token use after a model call.
final class UsageChanged extends TurnEvent {
  const UsageChanged({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.model,
    required this.turnUsage,
    required this.contextTokens,
    required this.contextWindow,
  });

  final ModelRef model;
  final LlmUsage turnUsage;
  final int contextTokens;
  final int contextWindow;
}

/// The agent waits for the user.
final class PromptOpened extends RuntimeEvent {
  const PromptOpened({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.prompt,
  });

  final OpenPrompt prompt;
}

/// The wait is over, whoever ended it. Every client must close its dialog.
final class PromptSettled extends RuntimeEvent {
  const PromptSettled({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.prompt,
    required this.by,
    this.choice,
    this.answeredBy,
    this.isPartlyAnswered = false,
  });

  final OpenPrompt prompt;
  final PromptSettledBy by;
  final ApprovalChoice? choice;

  /// Label of the client that answered.
  final String? answeredBy;

  /// Whether the time was over when only some of the questions had an answer.
  /// These count.
  final bool isPartlyAnswered;
}

enum TurnStatus { complete, interrupted, error }

/// What an answer is shown with when it did not come to be as usual.
@immutable
final class AnswerNotes {
  const AnswerNotes({required this.model, this.standsInFor, this.effort});

  /// The name of the model that answered.
  final String model;

  /// Why it answered instead of the usual one, if it did.
  final StandInReason? standsInFor;

  /// How long the words of the message asked it to think, as it got it.
  final ReasoningEffort? effort;

  /// As the reply is stored and sent to clients.
  JsonMap toJson() => {
    'model': model,
    'stands_in_for': ?standsInFor?.name,
    'effort': ?effort?.name,
  };
}

/// Why another model than the usual one answers.
enum StandInReason {
  /// The battery is almost empty, and this one is cheaper.
  battery,

  /// There is no network, and this one is in the user's own.
  offline,
}

/// The end of a turn. Sent exactly once, whatever happened.
final class TurnCompleted extends TurnEvent {
  const TurnCompleted({
    required super.cursor,
    required super.at,
    required super.agentId,
    required super.sessionId,
    required super.turnId,
    required super.admissionId,
    required super.generation,
    required this.submissionId,
    required this.status,
    required this.text,
    required this.usage,
    required this.messageIds,
    required this.duration,
    this.model,
    this.notes,
    this.reasoning = '',
    this.pictures = const [],
    this.media = const [],
    this.userMessageId,
    this.replyMessageId,
    this.failure,
    this.isSilent = false,
    this.repeatsSegment = false,
    this.standIn,
    this.limit,
  });

  final String submissionId;
  final TurnStatus status;

  /// The final segment of the reply, or what had been streamed of it.
  final String text;
  final String reasoning;

  /// The addresses of pictures from the web in [text] that can be loaded without
  /// asking.
  final List<String> pictures;
  final List<MediaPart> media;
  final ModelRef? model;

  /// Set when the answer did not come to be as usual.
  final AnswerNotes? notes;
  final LlmUsage usage;

  /// Row ids the turn stored, in order.
  final List<int> messageIds;
  final int? userMessageId;

  /// The row of the reply. When the turn was stopped without one, it is the
  /// hidden row that says so.
  final int? replyMessageId;
  final Duration duration;

  /// Set when [status] is `error`.
  final LlmException? failure;

  /// The agent chose not to answer, or the turn was machinery. Do not notify.
  final bool isSilent;

  /// The latest [SegmentSealed] with a text turned out to be the reply: only
  /// housekeeping came after it, and the agent had nothing to add. [text] is the
  /// same text once more, so a client that showed the segment must not show it
  /// again.
  final bool repeatsSegment;

  /// Set when another model answered than the one that was chosen.
  final StandIn? standIn;

  /// Set when the turn had to end before the agent was done.
  final TurnLimit? limit;
}

/// What can end a turn before the agent is done.
enum TurnLimit {
  /// The model wrote as much as it can, again and again.
  output,

  /// The agent used all its steps.
  steps,
}

/// A subagent started, reported something or finished.
final class SubagentChanged extends RuntimeEvent {
  const SubagentChanged({
    required super.cursor,
    required super.at,
    required super.agentId,
    required String super.sessionId,
    required this.subagentId,
    required this.goal,
    required this.status,
    this.childSessionId,
    this.text,
  });

  final String subagentId;
  final String goal;

  /// `queued`, `running`, `completed`, `failed`, `interrupted`.
  final String status;
  final String? childSessionId;
  final String? text;
}

/// Parts of the runtime a client may be listing.
enum Catalog {
  sessions,
  agents,
  models,
  tools,
  skills,
  cron,
  channels,
  memory,
  config,
}

/// A list changed; clients that show it should read it again.
///
/// What belongs to one agent carries its id, and tools are announced for each
/// agent. What all agents share (models, channels, the configuration) carries
/// the id of the default agent. A setting changed through the configuration
/// announces the lists it affects as well.
final class CatalogChanged extends RuntimeEvent {
  const CatalogChanged({
    required super.cursor,
    required super.at,
    required super.agentId,
    required this.catalog,
    super.sessionId,
  });

  final Catalog catalog;
}
