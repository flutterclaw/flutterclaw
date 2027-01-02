import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/principal.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';

/// Whether [by] may use a command that changes the phone. With
/// [alsoInMessenger] the owner may do it from their direct chat too.
bool mayChangePhone(
  Kernel kernel,
  Principal by, {
  bool alsoInMessenger = false,
}) => kernel.interactions.mayAdminister(
  alsoInMessenger ? _asOwnerInMessenger(by) : by,
);

/// Whether [by] is the owner, who writes in a messenger. Whoever may approve in
/// a direct chat is, and in a group the messenger says who is.
bool isOwnerInMessenger(Principal by) =>
    by.surface == Surface.directMessage && by.canApprove || by.isOwnerInGroup;

/// Asking with the right to administer keeps the guard against an agent that
/// operates the screen and could type the command itself.
Principal _asOwnerInMessenger(Principal by) => isOwnerInMessenger(by)
    ? Principal(
        id: by.id,
        surface: by.surface,
        canApprove: true,
        canAdminister: true,
        isOwnerInGroup: by.isOwnerInGroup,
      )
    : by;

/// The messenger [session] is a chat of. Null for a chat of an app.
ChannelView? messengerOf(Kernel kernel, SessionRecord session) =>
    session.chatId == null
    ? null
    : kernel.channels?.channels
          .where((channel) => channel.id == session.source)
          .firstOrNull;

/// Lets [agent] answer in [messenger], from the next message on.
Future<void> letAnswerIn(
  Kernel kernel,
  ChannelView messenger,
  AgentProfile agent,
) => kernel.config.patch({
  'channels': {
    messenger.id: {'agent': agent.isDefault ? null : agent.id},
  },
});
