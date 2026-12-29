import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../../services/delivery/owners_chat.dart';
import '../text_window.dart';
import '../tool_failure.dart';

/// A chat the agent has been in, and what it is called.
final class KnownChat {
  const KnownChat(this.target, this.name);

  final DeliveryTarget target;
  final String name;

  String get address => addressOf(target);

  /// For the user: `Ana (telegram:12345)`. The person chose the name, so the
  /// address always stands next to it.
  String get label =>
      name == target.chatId ? address : '${oneLine(name, 100)} ($address)';
}

/// `telegram:12345`, or `telegram:12345:7` for a thread.
String addressOf(DeliveryTarget target) =>
    [target.channel, target.chatId, ?target.threadId].join(':');

/// The chats of all channels, most recent first.
List<KnownChat> knownChats(Kernel kernel, {String? agentId}) {
  final channels = {
    for (final channel in kernel.channels?.channels ?? const <ChannelView>[])
      channel.id,
  };
  if (channels.isEmpty) return const [];
  final page = kernel.sessions.list(
    SessionQuery(
      agentId: agentId,
      sources: channels,
      archived: null,
      limit: 200,
    ),
  );
  final seen = <String>{};
  return [
    for (final session in page.sessions)
      if (session.chatId case final chatId?)
        if (seen.add('${session.source}:$chatId:${session.threadId ?? ''}'))
          KnownChat(
            DeliveryTarget(
              channel: session.source,
              chatId: chatId,
              threadId: session.threadId,
            ),
            session.contactName ?? session.title ?? chatId,
          ),
  ];
}

/// The names of a target for rules of the user: its address, and what the chat is
/// called. None when it is not clear who is meant.
List<String> namesOfTarget(Kernel kernel, String text) {
  try {
    final chat = resolveTarget(kernel, text);
    return [chat.address, '${chat.target.channel}:${chat.name}'];
  } on ToolFailure {
    return const [];
  }
}

/// Whether the user has let the person or the group of [target] in, or it is a
/// chat with one of their own accounts.
bool isLetIn(Kernel kernel, DeliveryTarget target) {
  final DeliveryTarget(:channel, :chatId) = target;
  final settings = kernel.config.snapshot.values
      .object('channels')
      ?.object(channel);
  if (settings == null) return false;
  final group = settings.object('groups')?.object(chatId);
  if (group != null) return group.flag('enabled');
  // A file written by hand can hold numbers for ids.
  final people = {
    for (final key in const ['owners', 'allow_from'])
      if (settings[key] case final List<Object?> ids)
        for (final id in ids) '$id'.trim(),
  };
  return people.contains(chatId) ||
      people.any(
        (id) => kernel.channels?.chatMeant(channel, id)?.id == chatId,
      ) ||
      kernel.sessions
          .list(SessionQuery(sources: {channel}, archived: null, limit: 200))
          .sessions
          .any(
            (chat) =>
                chat.chatId == chatId &&
                chat.chatType == 'direct' &&
                isChatWith(kernel, chat, people),
          );
}

/// Reads a target such as `telegram:12345`, `telegram:Ana` or `telegram`, which
/// is the private chat of the owner, or else the only chat there is. Throws a [ToolFailure] when it is not
/// clear who is meant.
KnownChat resolveTarget(Kernel kernel, String text, {String? agentId}) {
  final trimmed = text.trim();
  final colon = trimmed.indexOf(':');
  final channel = (colon < 0 ? trimmed : trimmed.substring(0, colon))
      .trim()
      .toLowerCase();
  final rest = colon < 0 ? '' : trimmed.substring(colon + 1).trim();
  final channels = kernel.channels?.channels ?? const <ChannelView>[];
  if (!channels.any((view) => view.id == channel)) {
    throw ToolFailure(
      channels.isEmpty
          ? 'No messaging channel is set up.'
          : 'There is no channel "$channel". Channels: '
                '${channels.map((view) => view.id).join(', ')}.',
    );
  }
  final chats = [
    for (final chat in knownChats(kernel, agentId: agentId))
      if (chat.target.channel == channel) chat,
  ];
  if (rest.isEmpty) {
    if (chats.length == 1) return chats.single;
    final owners = ownersChat(kernel, channel, agentId: agentId);
    for (final chat in chats) {
      if (chat.target.chatId == owners?.chatId &&
          chat.target.threadId == owners?.threadId) {
        return chat;
      }
    }
    throw ToolFailure(
      chats.isEmpty
          ? 'Nobody has written on $channel yet, so say to whom: '
                '$channel:<chat id>.'
          : 'Say to whom. Chats on $channel: '
                '${chats.take(20).map((chat) => '${chat.address} (${chat.name})').join(', ')}.',
    );
  }
  for (final chat in chats) {
    if (chat.address == '$channel:$rest') return chat;
  }
  // A phone number in any form is one person. What the user allows for them once
  // has to count for all forms.
  final meant = kernel.channels?.chatMeant(channel, rest);
  for (final chat in chats) {
    if (chat.target.chatId == meant?.id && chat.target.threadId == null) {
      return chat;
    }
  }
  final named = [
    for (final chat in chats)
      if (chat.name.toLowerCase() == rest.toLowerCase()) chat,
  ];
  if (named.length == 1) return named.single;
  if (named.length > 1) {
    throw ToolFailure(
      'Several chats are called "$rest": '
      '${named.map((chat) => chat.address).join(', ')}.',
    );
  }
  if (meant != null) {
    return KnownChat(
      DeliveryTarget(channel: channel, chatId: meant.id),
      meant.name,
    );
  }
  // An id looks like one; a name that nobody has is a mistake, not an address.
  if (!RegExp(r'^[@+#]?[\w.@+=:-]*\d[\w.@+=:-]*$').hasMatch(rest) &&
      !rest.startsWith('@') &&
      !rest.startsWith('#')) {
    throw ToolFailure(
      'Nobody on $channel is called "$rest". Use action "list" to see the '
      'chats.',
    );
  }
  final parts = rest.split(':');
  final hasThread = parts.length == 2;
  final target = DeliveryTarget(
    channel: channel,
    chatId: hasThread ? parts.first : rest,
    threadId: hasThread ? parts.last : null,
  );
  return KnownChat(target, target.chatId);
}
