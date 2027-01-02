import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'called_by_name.dart';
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

/// How [sender] stands in [chat], or without a sender whether the agent takes
/// part in [chat] at all.
Standing standingOf(ChatRef chat, SenderRef? sender, ChannelRules rules) {
  if (!rules.isEnabled) return Standing.ignored;
  if (chat.kind == ChatKind.group) {
    final group = rules.groups[chat.id];
    if (group == null) {
      // People mention an account of the owner because they mean the owner.
      return rules.isOwnersAccount ? Standing.ignored : Standing.asked;
    }
    final mayWrite =
        sender == null || rules.isOwner(sender) || group.mayWrite(sender);
    return group.isEnabled && mayWrite ? Standing.letIn : Standing.ignored;
  }
  final person = sender ?? SenderRef(id: chat.id);
  // Nothing keeps the owner out of their own chat with themselves.
  if (rules.isOwnersAccount && rules.isOwner(person)) return Standing.letIn;
  return switch (rules.directPolicy) {
    DirectPolicy.off => Standing.ignored,
    DirectPolicy.open => Standing.letIn,
    _ when rules.mayWrite(person) => Standing.letIn,
    DirectPolicy.ask => Standing.asked,
    DirectPolicy.allowlist => Standing.ignored,
  };
}

/// Whether the agent would listen to [sender] in [chat].
bool mayWriteIn(ChatRef chat, SenderRef sender, ChannelRules rules) =>
    switch (standingOf(chat, sender, rules)) {
      Standing.letIn => true,
      // In a group that the owner has not added.
      Standing.asked => rules.mayWrite(sender),
      Standing.ignored => false,
    };

/// Whether the agent answers in the group [chat] only what is addressed to it.
bool needsMention(ChatRef chat, ChannelRules rules) =>
    rules.groups[chat.id]?.needsMention ?? true;

/// Decides about [event]. The only place that does, for every channel, and it
/// comes before anything that costs data or tells the sender that somebody is
/// there.
///
/// [ownId] is the account of the bot, which on some channels hears itself.
/// [agentName] is what people call the agent that answers in this chat.
Access decideAccess(
  ChannelEvent event,
  ChannelRules rules, {
  required String? ownId,
  required DateTime now,
  String? agentName,
}) {
  final ChannelEvent(:chat, :sender) = event;
  if (!rules.isEnabled || sender.isBot || sender.id == ownId) {
    return Access.drop;
  }
  final isGroup = chat.kind == ChatKind.group;
  final limit = isGroup ? oldestGroupMessage : oldestDirectMessage;
  if (now.difference(event.at) > limit) return Access.drop;
  return isGroup
      ? _inGroup(event, rules, rules.groups[chat.id], agentName)
      : _inDirectChat(event, rules);
}

Access _inDirectChat(ChannelEvent event, ChannelRules rules) =>
    switch (standingOf(event.chat, event.sender, rules)) {
      Standing.letIn => Access.run,
      Standing.asked when event is MessageReceived => Access.askOwner,
      Standing.asked || Standing.ignored => Access.drop,
    };

Access _inGroup(
  ChannelEvent event,
  ChannelRules rules,
  GroupRules? group,
  String? agentName,
) {
  final (isForUs, text) = switch (event) {
    MessageReceived(:final isForUs, :final text) ||
    MessageEdited(:final isForUs, :final text) => (isForUs, text),
    _ => (true, ''),
  };
  if (group == null) {
    if (rules.isOwnersAccount || !isForUs) return Access.drop;
    // Whoever may write to the agent may do so here, with what a group gets.
    if (rules.mayWrite(event.sender)) return Access.run;
    return event is MessageReceived ? Access.askOwner : Access.drop;
  }
  if (!group.isEnabled) return Access.drop;
  if (!rules.isOwner(event.sender) && !group.mayWrite(event.sender)) {
    return Access.drop;
  }
  if (isForUs || !group.needsMention) return Access.run;
  if (agentName != null && callsByName(text, agentName)) return Access.run;
  return event is MessageReceived ? Access.contextOnly : Access.drop;
}
