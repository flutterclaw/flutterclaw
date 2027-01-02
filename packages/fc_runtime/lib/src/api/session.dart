import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'interaction.dart';
import 'prompt.dart';

export 'chat_route.dart';
export 'session_change.dart';
export 'session_query.dart';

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

  /// The source of a chat that a person begins from a chat of [source]. In the
  /// chat of a routine or a subagent nobody waits to be asked, and lists leave
  /// it out.
  static String ofChatBeside(String source) =>
      source == cron || source == subagent ? app : source;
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
    this.failedAt,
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

  /// When the last turn ended in a failure. Null as soon as another one begins.
  final DateTime? failedAt;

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
    this.authorName,
    this.turnId,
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

  /// Who wrote it, in a chat with several people. They choose the name.
  final String? authorName;

  /// The turn that stored it. A turn that goes on after a restart keeps its id.
  final String? turnId;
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
    this.waitNotice = '',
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

  /// [status] for as long as nothing has happened since. Unlike the note that
  /// another model answers, which stays, it ends with the first word.
  final String waitNotice;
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
    this.isTemporary = false,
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

  /// Whether nobody needs the session once the process has ended. The next start
  /// deletes it and does not go on with what it did.
  final bool isTemporary;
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
