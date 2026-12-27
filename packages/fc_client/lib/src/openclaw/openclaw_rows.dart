import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/chat.dart';
import '../api/plain_line.dart';
import 'openclaw_session_keys.dart';

/// Origins a list shows when its filter names none.
const _withPeople = {ChatOrigin.app, ChatOrigin.terminal, ChatOrigin.channel};

/// The row of a list for a session of the gateway.
ChatSummary summaryOf(
  SessionInfo row,
  String machineId, {
  required bool needsAnswer,
  String? preview,
}) {
  final key = SessionKey.parse(row.key, defaultAgentId: row.agentId);
  return ChatSummary(
    ref: ChatRef(
      machineId: machineId,
      agentId: row.agentId ?? key.agentId,
      chatId: row.key,
    ),
    title: row.label ?? row.title,
    preview: plainLine(preview ?? row.preview),
    origin: key.origin,
    channel: key.origin == ChatOrigin.channel
        ? row.channel ?? key.channel
        : null,
    lastActiveAt: row.updatedAt,
    isRunning: row.hasActiveRun,
    needsAnswer: needsAnswer,
    isPinned: row.isPinned,
    isArchived: row.isArchived,
    isUnread: row.isUnread,
    failedAt: row.failedAt,
  );
}

/// Whether [chat] belongs into a list with [filter], words aside.
bool matches(ChatFilter filter, ChatSummary chat) =>
    (filter.agentId == null || filter.agentId == chat.ref.agentId) &&
    filter.archived == chat.isArchived &&
    (filter.origins ?? _withPeople).contains(chat.origin);

/// Pinned ones first, then the most recently active.
int compareChats(ChatSummary a, ChatSummary b) {
  if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
  final at = a.lastActiveAt?.millisecondsSinceEpoch ?? 0;
  final other = b.lastActiveAt?.millisecondsSinceEpoch ?? 0;
  final byTime = other.compareTo(at);
  return byTime != 0 ? byTime : a.ref.chatId.compareTo(b.ref.chatId);
}
