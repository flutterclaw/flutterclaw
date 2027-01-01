import 'package:fc_core/fc_core.dart';

import '../../api/channel.dart';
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
/// be the owner's. [among] are ids of one of the accounts of the owner, when it
/// must be the chat with that one.
SessionRecord? ownersChat(
  Kernel kernel,
  String channel, {
  String? agentId,
  Set<String>? among,
}) {
  final ids = idsOn(kernel, channel, people: among);
  if (ids.isEmpty) return null;
  return kernel.sessions
      .list(SessionQuery(agentId: agentId, sources: {channel}, limit: 200))
      .sessions
      .where((session) => session.chatType == 'direct' && session.key != null)
      .where((chat) => isChatWith(kernel, chat, ids))
      .firstOrNull;
}

/// Whether [target] is a direct chat with the owner.
bool isOwnersTarget(Kernel kernel, DeliveryTarget target) {
  final ids = idsOn(kernel, target.channel);
  if (ids.contains(target.chatId)) return true;
  if (ids.isEmpty) return false;
  return kernel.sessions
      .list(SessionQuery(sources: {target.channel}, limit: 200))
      .sessions
      .where(
        (chat) => chat.chatType == 'direct' && chat.chatId == target.chatId,
      )
      .any((chat) => isChatWith(kernel, chat, ids));
}

/// Every id by which [people], or else the owner, are known on [channel]: see
/// [ChannelHub.idsOf]. While the messengers are not there, it is what the
/// settings say.
Set<String> idsOn(Kernel kernel, String channel, {Set<String>? people}) =>
    kernel.channels?.idsOf(channel, people: people) ??
    people ??
    listedOn(kernel, channel, 'owners');

/// The people whom the settings of [channel] name under [key].
Set<String> listedOn(Kernel kernel, String channel, String key) {
  final settings = kernel.config.snapshot.values
      .object('channels')
      ?.object(channel);
  final listed = settings?[key];
  // A file written by hand can hold numbers for ids.
  return {
    if (listed is List<Object?>)
      for (final id in listed) '$id'.trim(),
  };
}

/// Whether the direct chat [chat] is with somebody who has one of [ids], which
/// come from [idsOn].
bool isChatWith(Kernel kernel, SessionRecord chat, Set<String> ids) {
  if (ids.contains(chat.chatId)) return true;
  // On Slack and Discord a direct chat has another id than the person. Whoever
  // wrote there last tells who it is, also before their next message says it.
  final prefix = '${chat.source}:';
  final person = kernel.store.admissions
      .speakersOf(chat.id)
      .map((by) => by.id)
      .where((id) => id.startsWith(prefix))
      .lastOrNull;
  return person != null && ids.contains(person.substring(prefix.length));
}
