import 'package:meta/meta.dart';

/// Where a conversation in a messenger takes place, for the agent that has it.
@immutable
final class ChatPlace {
  const ChatPlace({
    required this.agentId,
    required this.channel,
    required this.type,
    required this.chatId,
    this.threadId,
  });

  final String agentId;

  /// The id of the messenger, which is the source of its sessions.
  final String channel;

  /// `direct`, `group` or `stranger`.
  final String type;
  final String chatId;

  /// Topic or thread, when it is a conversation of its own.
  final String? threadId;

  /// The routing key, by which the next message finds the conversation. Ids keep
  /// their capitals, because Slack and Signal tell them apart.
  String get key => [
    'agent',
    agentId,
    channel,
    type,
    chatId,
    if (threadId case final thread?) ...['thread', thread],
  ].join(':');
}
