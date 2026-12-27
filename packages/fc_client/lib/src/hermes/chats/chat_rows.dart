/// A session of Hermes as a row of the chat list.
library;

import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/plain_line.dart';

/// Messengers Hermes can be reached through, by the name it gives their
/// sessions.
const Set<String> channelSources = {
  'telegram',
  'discord',
  'slack',
  'teams',
  'mattermost',
  'matrix',
  'signal',
  'whatsapp',
  'whatsapp_cloud',
  'bluebubbles',
  'photon',
  'homeassistant',
  'email',
  'sms',
  'irc',
  'line',
  'simplex',
  'buzz',
  'ntfy',
  'raft',
  'googlechat',
  'google_chat',
  'weixin',
  'wecom',
  'qqbot',
  'yuanbao',
  'dingtalk',
  'feishu',
};

const Set<String> _terminalSources = {'cli', 'tui', 'local'};
const Set<String> _routineSources = {'cron'};
const Set<String> _helperSources = {'subagent'};
const Set<String> _apiSources = {
  'api_server',
  'webhook',
  'kanban',
  'tool',
  'oneshot',
};

/// The sources whose chats have [origin]. Sources this app does not know count
/// as made in an app, so the origin [ChatOrigin.app] has no complete list.
Set<String> sourcesOf(ChatOrigin origin) => switch (origin) {
  ChatOrigin.app => const {'gui', 'desktop', 'webapp', 'web', 'mobile', 'acp'},
  ChatOrigin.terminal => _terminalSources,
  ChatOrigin.channel => channelSources,
  ChatOrigin.routine => _routineSources,
  ChatOrigin.helper => _helperSources,
  ChatOrigin.api => _apiSources,
};

ChatOrigin originOf(String? source) => switch (source) {
  null || '' => ChatOrigin.app,
  _ when _terminalSources.contains(source) => ChatOrigin.terminal,
  _ when channelSources.contains(source) => ChatOrigin.channel,
  _ when _routineSources.contains(source) => ChatOrigin.routine,
  _ when _helperSources.contains(source) => ChatOrigin.helper,
  _ when _apiSources.contains(source) || source.startsWith('plugin:') =>
    ChatOrigin.api,
  _ => ChatOrigin.app,
};

/// Whether a chat of [origin] belongs to a list with [filter].
bool showsOrigin(ChatFilter filter, ChatOrigin origin) =>
    filter.origins?.contains(origin) ??
    switch (origin) {
      ChatOrigin.app || ChatOrigin.terminal || ChatOrigin.channel => true,
      ChatOrigin.routine || ChatOrigin.helper || ChatOrigin.api => false,
    };

/// [row] as the list shows it. [agentId] is its profile, unless the row says
/// otherwise.
ChatSummary summaryOf(
  HermesSessionRow row, {
  required String machineId,
  required String agentId,
}) {
  final origin = originOf(row.source);
  return ChatSummary(
    ref: ChatRef(
      machineId: machineId,
      agentId: row.profile ?? agentId,
      chatId: row.id,
    ),
    title: row.title,
    preview: plainLine(row.preview),
    origin: origin,
    channel: origin == ChatOrigin.channel ? row.source : null,
    lastActiveAt: row.lastActiveAt,
    isRunning: row.isRunning,
    isPinned: row.isPinned,
    isArchived: row.isArchived,
    isUnread: row.isUnread,
    failedAt: row.failedAt,
  );
}

/// The order of every list: pinned first, then the most recently active.
int compareRows(ChatSummary a, ChatSummary b) {
  if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
  final first = a.lastActiveAt;
  final second = b.lastActiveAt;
  if (first != null && second != null) {
    final byTime = second.compareTo(first);
    if (byTime != 0) return byTime;
  } else if (first != second) {
    return first == null ? 1 : -1;
  }
  return a.ref.chatId.compareTo(b.ref.chatId);
}
