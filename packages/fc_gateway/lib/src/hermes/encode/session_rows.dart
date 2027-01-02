import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:path/path.dart' as p;

import '../rest/views/workspace_paths.dart';
import 'names.dart';
import 'outside_chat.dart';

/// The working directory of [session] as clients see it, below
/// [VirtualWorkspace.root].
String sessionFolder(SessionRecord session, AgentProfile? agent) {
  final folder = session.workspace;
  if (folder == null || agent == null) return VirtualWorkspace.root;
  if (!p.isWithin(agent.workspace, folder)) return VirtualWorkspace.root;
  return VirtualWorkspace.of(
    p.split(p.relative(folder, from: agent.workspace)).join('/'),
  );
}

/// Until when a session was read, as Hermes counts: null is one that nobody has
/// to read, 0 one that was never read or that somebody marked as unread.
double? readMark(SessionRecord session) {
  final read = session.lastReadAt;
  if (!session.isUnread) return epochOrNull(read);
  return read == null || !read.isBefore(session.lastActivityAt)
      ? 0
      : read.epochSeconds;
}

/// A session in the answer to `session.list`. The [forPicker] columns are the
/// ones a chooser shows.
JsonMap sessionListRow(
  ClawRuntime runtime,
  SessionRecord session,
  AgentProfile? agent, {
  bool forPicker = false,
}) => {
  'session_id': session.id,
  'id': session.id,
  'title': session.title ?? '',
  'source': session.source,
  'started_at': session.startedAt.epochSeconds,
  'message_count': session.messageCount,
  'model': modelOfSession(runtime, session)?.model,
  'running': session.isRunning,
  'unread': session.isUnread,
  'last_read_at': readMark(session),
  if (forPicker) ...{
    'resolved_id': session.id,
    'preview': session.preview,
    'last_active_at': session.lastActivityAt.epochSeconds,
    'cwd': sessionFolder(session, agent),
    'workspace': sessionFolder(session, agent),
    'git_branch': null,
    'pinned': session.isPinned,
  },
};

/// A session in the answers of `GET /api/sessions` and the other REST lists.
///
/// The bookkeeping of Hermes' own database that a phone has no use for keeps the
/// value it has in an untouched row, because clients read some of it. There is
/// no `_lineage_root_id`: it joins the parts of one long chat, which are never
/// apart here, and clients hide a branch that has one.
JsonMap sessionRow(ClawRuntime runtime, SessionRecord session) {
  final agent = runtime.agents.find(session.agentId);
  final profile = session.agentId;
  final model = modelOfSession(runtime, session);
  final usage = session.usage;
  return {
    'id': session.id,
    'runtime_revision': session.revision,
    'runtime_generation': session.generation,
    'source': session.source,
    'created_source': session.source,
    'user_id': null,
    'session_key': session.key ?? session.id,
    'chat_id': session.chatId,
    'chat_type': shownChatType(session),
    'thread_id': session.threadId,
    'display_name': session.contactName,
    'model': model?.model,
    'parent_session_id': session.parentId,
    'started_at': session.startedAt.epochSeconds,
    'ended_at': epochOrNull(session.endedAt),
    'end_reason': session.endReason,
    'message_count': session.messageCount,
    'tool_call_count': session.toolCallCount,
    'input_tokens': usage.input,
    'output_tokens': usage.output,
    'cache_read_tokens': usage.cacheRead,
    'cache_write_tokens': usage.cacheWrite,
    'reasoning_tokens': usage.reasoning,
    'cwd': sessionFolder(session, agent),
    'git_branch': null,
    'git_repo_root': null,
    'billing_provider': model?.provider,
    'billing_base_url': null,
    'billing_mode': null,
    'estimated_cost_usd': session.costUsd,
    'actual_cost_usd': null,
    'cost_status': session.costUsd == null ? 'unknown' : 'estimated',
    'cost_source': session.costUsd == null ? 'none' : 'provider_models_api',
    'title': session.title,
    'title_source': session.titleIsAutomatic ? 'llm' : 'user',
    'last_activity_at': session.lastActivityAt.epochSeconds,
    'turn_started_at': epochOrNull(session.turnStartedAt),
    'last_turn_failed_at': epochOrNull(session.failedAt),
    'api_call_count': usage.calls,
    'profile_name': profile,
    'archived': session.isArchived,
    'pinned': session.isPinned,
    'hidden': session.isHidden ? 1 : 0,
    'last_read_at': readMark(session),
    'project_id': session.projectId,
    'last_active': session.lastActivityAt.epochSeconds,
    'preview': session.preview,
    'unread': session.isUnread,
    'is_active': session.isRunning,
    'profile': profile,
    'is_default_profile': isRootProfile(runtime, profile),
  };
}

/// A session in the answer to `session.active_list`.
JsonMap activeSessionRow(
  ClawRuntime runtime,
  SessionRecord session, {
  required String status,
  required bool isCurrent,
}) => {
  'current': isCurrent,
  'id': session.id,
  'session_key': session.id,
  'last_active': session.lastActivityAt.epochSeconds,
  'started_at': session.startedAt.epochSeconds,
  'message_count': session.messageCount,
  'model': modelOfSession(runtime, session)?.model ?? '',
  'preview': session.preview,
  'title': session.title ?? '',
  'source': session.source,
  'status': status,
  'turn_started_at': epochOrNull(session.turnStartedAt),
};
