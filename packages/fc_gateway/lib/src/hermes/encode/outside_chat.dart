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

/// The same for clients, in the settings of a session: with it they know that
/// `prompt.submit` takes `deliver`. Null takes back what they knew. Ours.
JsonMap? outsideChatRow(ClawRuntime runtime, SessionRecord session) =>
    outsideChannel(runtime, session) == null
    ? null
    : withoutNulls({
        'channel': session.source,
        'chat_type': session.chatType,
        'name': session.contactName,
      });
