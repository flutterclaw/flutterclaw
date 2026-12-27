import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcTone, OrbState;
import 'package:flutter/foundation.dart' show immutable;

import '../../../words/words.dart';

/// What an agent is doing at this moment.
@immutable
final class AgentNow {
  const AgentNow({this.chat, this.isWaiting = false, this.isReachable = true});

  /// Finds it among everything that is going on in [chats] and in the [asks] of
  /// its machine.
  factory AgentNow.of({
    required String machineId,
    required String agentId,
    required Iterable<ChatSummary> chats,
    required Iterable<Ask> asks,
    bool isReachable = true,
  }) {
    bool isOurs(ChatRef chat) =>
        chat.machineId == machineId && chat.agentId == agentId;
    final waiting = asks.where((ask) => isOurs(ask.chat)).firstOrNull;
    final chat = chats
        .where(
          (chat) =>
              isOurs(chat.ref) &&
              (waiting == null ? chat.isRunning : chat.ref == waiting.chat),
        )
        .firstOrNull;
    return AgentNow(
      chat: chat,
      isWaiting: waiting != null,
      isReachable: isReachable,
    );
  }

  /// The chat it works on, or in which it waits. Null when nothing is going on,
  /// and when the chat is not among those that are loaded.
  final ChatSummary? chat;

  /// It asked something and cannot go on without an answer.
  final bool isWaiting;

  /// Whether its machine answers. What else is said here may be out of date if
  /// it does not.
  final bool isReachable;

  bool get isIdle => !isReachable || (chat == null && !isWaiting);

  OrbState get orb => switch (this) {
    _ when !isReachable => OrbState.off,
    _ when isWaiting => OrbState.needsYou,
    _ when chat != null => OrbState.working,
    _ => OrbState.idle,
  };

  FcTone? get tone => isReachable && isWaiting ? FcTone.needsYou : null;

  /// "Working on “Compare heat pumps”". Null when there is nothing to say.
  String? text(Words words) {
    if (isIdle) return null;
    return switch ((isWaiting, chat?.title)) {
      (true, final title?) => words.agentsWaitingIn(title),
      (true, null) => words.agentsWaiting,
      (false, final title?) => words.agentsWorkingOn(title),
      (false, null) => words.agentsWorking,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is AgentNow &&
      other.chat?.ref == chat?.ref &&
      other.chat?.title == chat?.title &&
      other.isWaiting == isWaiting &&
      other.isReachable == isReachable;

  @override
  int get hashCode =>
      Object.hash(chat?.ref, chat?.title, isWaiting, isReachable);
}
