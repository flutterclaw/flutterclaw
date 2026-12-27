import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'interaction.dart';
import 'prompt.dart';

/// Well-known values of [SessionRecord.source]. The names are those of Hermes,
/// whose clients group the sidebar by them; channels use their own id.
abstract final class SessionSource {
  static const String app = 'gui';
  static const String cli = 'cli';
  static const String tui = 'tui';
  static const String api = 'api_server';
  static const String cron = 'cron';
  static const String subagent = 'subagent';
  static const String tool = 'tool';
}

/// A conversation, without its messages.
@immutable
final class SessionRecord {
  const SessionRecord({
    required this.id,
    required this.agentId,
    required this.source,
    required this.startedAt,
    required this.lastActivityAt,
    required this.revision,
    required this.generation,
    this.key,
    this.title,
    this.titleIsAutomatic = false,
    this.preview = '',
    this.model,
    this.effort,
    this.endedAt,
    this.endReason,
    this.messageCount = 0,
    this.toolCallCount = 0,
    this.usage = LlmUsage.zero,
    this.contextTokens = 0,
    this.costUsd,
    this.workspace,
    this.projectId,
    this.parentId,
    this.rootId,
    this.chatId,
    this.chatType,
    this.threadId,
    this.contactName,
    this.isPinned = false,
    this.isArchived = false,
    this.isHidden = false,
    this.lastReadAt,
    this.isUnread = false,
    this.turnStartedAt,
  });

  final String id;

  /// The agent, called profile by Hermes.
  final String agentId;

  /// Origin of the conversation; see [SessionSource].
  final String source;

  /// Routing key in OpenClaw form, such as `agent:default:telegram:direct:42`.
  /// Null for chats that only have an id.
  final String? key;
  final String? title;

  /// True while the title was generated and the user has not changed it.
  final bool titleIsAutomatic;

  /// Start of the latest message, on one line.
  final String preview;

  /// Null means the agent's default model.
  final ModelRef? model;
  final ReasoningEffort? effort;
  final DateTime startedAt;
  final DateTime lastActivityAt;
  final DateTime? endedAt;
  final String? endReason;
  final int messageCount;
  final int toolCallCount;

  /// Everything spent in this session.
  final LlmUsage usage;

  /// Tokens the latest model call read: how full the context window is.
  final int contextTokens;
  final double? costUsd;

  /// Working directory of file tools.
  final String? workspace;
  final String? projectId;

  /// The session this one was branched or compacted from.
  final String? parentId;

  /// First session of a compaction chain.
  final String? rootId;

  /// Where the conversation lives on its messaging channel.
  final String? chatId;
  final String? chatType;
  final String? threadId;
  final String? contactName;

  final bool isPinned;
  final bool isArchived;
  final bool isHidden;
  final DateTime? lastReadAt;
  final bool isUnread;

  /// Set while a turn runs.
  final DateTime? turnStartedAt;

  /// Increases with every applied mutation. Compare-and-swap token.
  final int revision;

  /// Increases when a turn is claimed or the history is rewritten. Events and
  /// controls of an older generation are stale.
  final int generation;

  bool get isRunning => turnStartedAt != null;
}

/// A stored message.
@immutable
final class MessageRecord {
  const MessageRecord({
    required this.id,
    required this.sessionId,
    required this.role,
    required this.at,
    this.text = '',
    this.media = const [],
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.isError = false,
    this.reasoning,
    this.displayKind,
    this.displayText,
    this.displayData = const {},
    this.isActive = true,
    this.isCompacted = false,
    this.finish,
    this.submissionId,
    this.externalId,
    this.usage,
  });

  /// Row id: unique in the database and increasing within a session.
  final int id;
  final String sessionId;

  /// `user`, `assistant`, `tool` or `system`.
  final String role;

  /// Plain text of the message, or of the tool result.
  final String text;
  final List<MediaPart> media;
  final List<ToolCallPart> toolCalls;

  /// On tool messages, the call they answer.
  final String? toolCallId;
  final String? toolName;
  final bool isError;
  final String? reasoning;

  /// How to show a message that is not a plain chat bubble: `steer`,
  /// `failed_turn`, `compaction`, `hidden`… Null for ordinary messages.
  final String? displayKind;

  /// Text to show instead of [text].
  final String? displayText;
  final JsonMap displayData;
  final DateTime at;

  /// False once a rewind removed the message from the conversation.
  final bool isActive;

  /// True once compaction replaced the message by a summary. It is still shown
  /// but no longer sent to the model.
  final bool isCompacted;
  final String? finish;

  /// Client's id of the prompt that produced a user message.
  final String? submissionId;

  /// The message id on its channel.
  final String? externalId;
  final LlmUsage? usage;
}

/// Item of the agent's visible to-do list.
@immutable
final class TodoItem {
  const TodoItem({required this.id, required this.text, required this.status});

  final String id;
  final String text;

  /// `pending`, `in_progress`, `completed` or `cancelled`.
  final String status;
}

/// Everything a client needs to paint a session, turn in progress included.
///
/// It is taken together with [eventCursor] in one step, so a client that shows
/// the snapshot and then applies later events misses and repeats nothing.
@immutable
final class SessionSnapshot {
  const SessionSnapshot({
    required this.session,
    required this.messages,
    required this.pending,
    required this.prompts,
    required this.eventCursor,
    this.hasMoreMessages = false,
    this.queueHeld = false,
    this.todos = const [],
    this.live,
  });

  final SessionRecord session;

  /// In chronological order; null when the caller asked to omit them.
  final List<MessageRecord>? messages;

  /// Whether older messages exist than the first of [messages].
  final bool hasMoreMessages;

  /// Queued and running prompts, oldest first.
  final List<Admission> pending;

  /// Unanswered approvals and questions.
  final List<OpenPrompt> prompts;

  /// The user pressed Stop: queued prompts wait until the queue is resumed.
  final bool queueHeld;
  final List<TodoItem> todos;

  /// What the running turn has streamed but not stored yet.
  final LiveTurn? live;

  /// Position of the snapshot in [RuntimeEvent] order.
  final int eventCursor;
}

/// The unsaved part of a running turn.
@immutable
final class LiveTurn {
  const LiveTurn({
    required this.turnId,
    required this.admissionId,
    required this.generation,
    required this.startedAt,
    required this.segment,
    required this.text,
    required this.reasoning,
    required this.status,
    required this.tools,
  });

  final String turnId;
  final String admissionId;
  final int generation;
  final DateTime startedAt;

  /// Index of the text segment being streamed; see `TextStreamed`.
  final int segment;
  final String text;
  final String reasoning;

  /// Replaceable status line, such as "Compacting the conversation".
  final String status;
  final List<LiveTool> tools;
}

@immutable
final class LiveTool {
  const LiveTool({
    required this.callId,
    required this.name,
    required this.summary,
    required this.startedAt,
  });

  final String callId;
  final String name;
  final String summary;
  final DateTime startedAt;
}

/// Parameters of a new session.
@immutable
final class NewSession {
  const NewSession({
    required this.requestId,
    this.agentId,
    this.source = SessionSource.app,
    this.key,
    this.title,
    this.model,
    this.effort,
    this.workspace,
    this.projectId,
    this.isHidden = false,
    this.maxTurns,
    this.toolsets,
    this.skills = const [],
    this.chatId,
    this.chatType,
    this.threadId,
    this.contactName,
    this.parentId,
  });

  /// Makes creation idempotent: the same principal and id always give the same
  /// session, and different parameters under one id are refused.
  final String requestId;

  /// Null means the default agent.
  final String? agentId;
  final String source;
  final String? key;
  final String? title;
  final ModelRef? model;
  final ReasoningEffort? effort;
  final String? workspace;
  final String? projectId;
  final bool isHidden;
  final int? maxTurns;

  /// Null means the agent's own toolsets.
  final List<String>? toolsets;
  final List<String> skills;
  final String? chatId;
  final String? chatType;
  final String? threadId;
  final String? contactName;
  final String? parentId;
}

enum SessionOrder { recentActivity, created }

@immutable
final class SessionQuery {
  const SessionQuery({
    this.agentId,
    this.text,
    this.sources,
    this.excludeSources = const {},
    this.archived = false,
    this.includeHidden = false,
    this.includeChildren = false,
    this.minMessages = 0,
    this.order = SessionOrder.recentActivity,
    this.limit = 50,
    this.offset = 0,
    this.cursor,
  });

  /// Null means every agent.
  final String? agentId;

  /// Filters by title and preview.
  final String? text;
  final Set<String>? sources;
  final Set<String> excludeSources;

  /// False lists active sessions, true archived ones, null both.
  final bool? archived;
  final bool includeHidden;
  final bool includeChildren;
  final int minMessages;
  final SessionOrder order;
  final int limit;
  final int offset;

  /// Takes precedence over [offset].
  final String? cursor;
}

@immutable
final class SessionPage {
  const SessionPage({
    required this.sessions,
    required this.total,
    this.nextCursor,
  });

  final List<SessionRecord> sessions;

  /// Number of sessions matching the query, on all pages.
  final int total;
  final String? nextCursor;
}

@immutable
final class MessagePage {
  const MessagePage({
    required this.messages,
    required this.total,
    required this.hasMore,
    this.nextCursor,
  });

  /// Always chronological, also when paging backwards.
  final List<MessageRecord> messages;
  final int total;

  /// Whether there is more in the direction being paged.
  final bool hasMore;
  final String? nextCursor;
}

@immutable
final class MessageQuery {
  const MessageQuery({
    this.limit = 100,
    this.beforeId,
    this.afterId,
    this.offset = 0,
    this.newestFirstPage = true,
    this.includeCompacted = true,
    this.includeInactive = false,
  });

  final int limit;

  /// Only messages with a lower, or higher, row id.
  final int? beforeId;
  final int? afterId;
  final int offset;

  /// Whether pages start at the end of the conversation.
  final bool newestFirstPage;
  final bool includeCompacted;
  final bool includeInactive;
}

@immutable
final class SearchHit {
  const SearchHit({
    required this.session,
    required this.snippet,
    this.messageId,
    this.role,
    this.at,
  });

  final SessionRecord session;

  /// Text around the match, with matches between `>>>` and `<<<`.
  final String snippet;
  final int? messageId;
  final String? role;
  final DateTime? at;
}

/// An edit to a session.
@immutable
sealed class SessionChange {
  const SessionChange();

  /// Whether the edit rewrites history or configuration a running turn uses.
  /// Such edits must name the generation they are based on and are refused
  /// while a turn runs.
  bool get needsGeneration => false;
}

/// Changes the title or how the session is listed. Null keeps a value.
final class ChangeListing extends SessionChange {
  const ChangeListing({
    this.title,
    this.isPinned,
    this.isArchived,
    this.isHidden,
    this.isUnread,
    this.projectId,
    this.detachProject = false,
  });

  final String? title;
  final bool? isPinned;
  final bool? isArchived;
  final bool? isHidden;
  final bool? isUnread;
  final String? projectId;
  final bool detachProject;
}

final class DeleteSession extends SessionChange {
  const DeleteSession({this.keepPinned = false});

  final bool keepPinned;

  @override
  bool get needsGeneration => true;
}

/// Copies the conversation, up to a message, into a new session.
final class BranchSession extends SessionChange {
  const BranchSession({this.title, this.throughMessageId});

  final String? title;
  final int? throughMessageId;

  @override
  bool get needsGeneration => true;
}

/// Goes back to before a user message.
final class RewindSession extends SessionChange {
  const RewindSession(this.messageId);

  final int messageId;

  @override
  bool get needsGeneration => true;
}

/// Replaces the older part of the conversation by a summary.
final class CompactSession extends SessionChange {
  const CompactSession({this.focus, this.previewOnly = false});

  /// What the summary should pay attention to.
  final String? focus;

  /// Only tells what would happen now. A repeated request looks again.
  final bool previewOnly;

  @override
  bool get needsGeneration => true;
}

/// Starts over under the same routing key.
final class ResetSession extends SessionChange {
  const ResetSession();

  @override
  bool get needsGeneration => true;
}

final class ChangeModel extends SessionChange {
  const ChangeModel(this.model, {this.effort});

  /// Null returns to the agent's default model.
  final ModelRef? model;
  final ReasoningEffort? effort;

  @override
  bool get needsGeneration => true;
}

final class ChangeEffort extends SessionChange {
  const ChangeEffort(this.effort);

  final ReasoningEffort? effort;
}

final class ChangeWorkspace extends SessionChange {
  const ChangeWorkspace(this.path);

  final String path;
}

/// A [SessionChange] with what makes it safe to retry and to race.
@immutable
final class SessionMutation {
  const SessionMutation({
    required this.sessionId,
    required this.requestId,
    required this.change,
    this.expectedRevision,
    this.expectedGeneration,
  });

  final String sessionId;

  /// The same principal, session and id with the same change returns the first
  /// receipt again; with another change it is refused.
  final String requestId;
  final SessionChange change;

  /// Null skips the check, which only the app itself should do.
  final int? expectedRevision;
  final int? expectedGeneration;
}

enum MutationStatus { applied, preview, noop, confirmationRequired }

/// What a mutation did.
@immutable
final class MutationReceipt {
  const MutationReceipt({
    required this.sessionId,
    required this.revision,
    required this.generation,
    required this.change,
    this.status = MutationStatus.applied,
    this.targetSessionId,
    this.deletedIds = const [],
    this.copiedMessages,
    this.removedMessages,
    this.messageCount,
    this.summary,
    this.confirmMessage,
  });

  final String sessionId;
  final int revision;
  final int generation;
  final SessionChange change;
  final MutationStatus status;

  /// The session to continue in, after a branch, a reset or a compaction that
  /// moved the conversation.
  final String? targetSessionId;
  final List<String> deletedIds;
  final int? copiedMessages;
  final int? removedMessages;
  final int? messageCount;
  final String? summary;
  final String? confirmMessage;
}
