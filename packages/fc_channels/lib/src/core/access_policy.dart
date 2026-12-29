import '../adapter/channel_event.dart';
import 'channel_rules.dart';

/// What may happen with something that arrived.
enum Access {
  /// It reaches the agent.
  run,

  /// The agent may read it the next time somebody addresses it in that group.
  contextOnly,

  /// Nobody knows the sender or the group yet: the owner decides.
  askOwner,
  drop,
}

/// Messages that waited longer than this for the phone are not answered: the
/// conversation has moved on.
const Duration oldestDirectMessage = Duration(hours: 24);
const Duration oldestGroupMessage = Duration(hours: 1);

/// Decides about [event]. The only place that does, for every channel, and it
/// comes before anything that costs data or tells the sender that somebody is
/// there.
///
/// [ownId] is the account of the bot, which on some channels hears itself.
Access decideAccess(
  ChannelEvent event,
  ChannelRules rules, {
  required String? ownId,
  required DateTime now,
}) {
  final ChannelEvent(:chat, :sender) = event;
  if (!rules.isEnabled || sender.isBot || sender.id == ownId) {
    return Access.drop;
  }
  final isGroup = chat.kind == ChatKind.group;
  final limit = isGroup ? oldestGroupMessage : oldestDirectMessage;
  if (now.difference(event.at) > limit) return Access.drop;
  return isGroup
      ? _inGroup(event, rules, rules.groups[chat.id])
      : _inDirectChat(event, rules);
}

Access _inDirectChat(ChannelEvent event, ChannelRules rules) =>
    switch (rules.directPolicy) {
      DirectPolicy.off => Access.drop,
      _ when rules.mayWrite(event.sender) => Access.run,
      DirectPolicy.ask when event is MessageReceived => Access.askOwner,
      DirectPolicy.ask || DirectPolicy.allowlist => Access.drop,
    };

Access _inGroup(ChannelEvent event, ChannelRules rules, GroupRules? group) {
  final isForUs = event is! MessageReceived || event.isForUs;
  if (group == null) {
    if (!isForUs) return Access.drop;
    // Whoever may write to the agent may do so here, with what a group gets.
    if (rules.mayWrite(event.sender)) return Access.run;
    return event is MessageReceived ? Access.askOwner : Access.drop;
  }
  if (!group.isEnabled) return Access.drop;
  if (!rules.isOwner(event.sender) && !group.mayWrite(event.sender)) {
    return Access.drop;
  }
  return isForUs || !group.needsMention ? Access.run : Access.contextOnly;
}
