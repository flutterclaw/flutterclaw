import 'package:fc_core/fc_core.dart';

import '../../api/prompt.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';

/// The chat of a session that belongs to a channel.
DeliveryTarget? chatOf(SessionRecord session) => session.chatId == null
    ? null
    : DeliveryTarget(
        channel: session.source,
        chatId: session.chatId!,
        threadId: session.threadId,
      );

/// The latest direct chat on [channel] that is with the owner, of any agent or
/// of [agentId]. Contacts the owner accepted have direct chats too, and must
/// never receive something this way, so a chat counts only when it is known to
/// be the owner's. [among] are the ids of one of the accounts of the owner, when
/// it must be the chat with that one.
SessionRecord? ownersChat(
  Kernel kernel,
  String channel, {
  String? agentId,
  Set<String>? among,
}) {
  final settings = kernel.config.snapshot.values
      .object('channels')
      ?.object(channel);
  final listed = settings?['owners'];
  // A file written by hand can hold numbers for ids.
  final owners =
      among ??
      {
        if (listed is List<Object?>)
          for (final id in listed) '$id'.trim(),
      };
  if (owners.isEmpty) return null;
  return kernel.sessions
      .list(SessionQuery(agentId: agentId, sources: {channel}, limit: 200))
      .sessions
      .where((session) => session.chatType == 'direct' && session.key != null)
      .where((chat) => isChatWith(kernel, chat, owners))
      .firstOrNull;
}

/// Whether the direct chat [chat] is with one of the accounts [ids].
bool isChatWith(Kernel kernel, SessionRecord chat, Set<String> ids) {
  if (ids.contains(chat.chatId)) return true;
  // Slack and Discord number their direct chats apart from the accounts, so
  // there the sender of the latest prompt tells who it is.
  final latest = kernel.sessions
      .messages(chat.id, const MessageQuery(limit: 20))
      .messages
      .reversed
      .map((message) => message.submissionId)
      .nonNulls
      .firstOrNull;
  return latest != null &&
      ids.any(
        (id) =>
            kernel.store.admissions.findSubmission(
              sessionId: chat.id,
              submissionId: latest,
              principalId: '${chat.source}:$id',
            ) !=
            null,
      );
}
