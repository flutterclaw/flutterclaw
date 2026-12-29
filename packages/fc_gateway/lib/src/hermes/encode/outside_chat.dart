import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The messenger that [session] is a chat of. Null for other sessions, and when
/// the messenger is not set up any more.
ChannelView? outsideChannel(ClawRuntime runtime, SessionRecord session) =>
    session.chatId == null
    ? null
    : runtime.channels?.channels
          .where((view) => view.id == session.source && view.isConfigured)
          .firstOrNull;

/// The chat in that messenger, as the place for an answer.
DeliveryTarget? outsideTarget(ClawRuntime runtime, SessionRecord session) =>
    outsideChannel(runtime, session) == null
    ? null
    : DeliveryTarget(
        channel: session.source,
        chatId: session.chatId!,
        threadId: session.threadId,
      );

/// The chat type of [session] as clients know it. That the owner has not let the
/// other one in is of no meaning to them: it is a chat with one person.
String? shownChatType(SessionRecord session) =>
    session.chatType == 'stranger' ? 'direct' : session.chatType;

/// The same for clients, in the settings of a session: with it they know that
/// `prompt.submit` takes `deliver`. Null takes back what they knew. Ours.
JsonMap? outsideChatRow(ClawRuntime runtime, SessionRecord session) =>
    outsideChannel(runtime, session) == null
    ? null
    : withoutNulls({
        'channel': session.source,
        'chat_type': shownChatType(session),
        'name': session.contactName,
      });
