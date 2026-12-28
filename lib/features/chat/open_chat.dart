import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_acts.dart';
import 'chat_sounds.dart';
import 'composer/draft_desk.dart';
import 'lines/chat_lines.dart';
import 'lines/live_texts.dart';

/// Everything that belongs to a chat for as long as its page is there.
final class OpenChat {
  /// [message] is what the user has begun to write to another agent.
  factory OpenChat(
    ChatRef chat, {
    required Machine machine,
    required DateTime now,
    required FcAttachment Function(ChatFile file) look,
    required BuildContext page,
    required WidgetRef ref,
    required ChatSounds sounds,
    ChatMessage? message,
  }) {
    final handle = machine.openChat(chat.agentId, chat.chatId);
    final desk = DraftDesk(handle, look: look, message: message);
    return OpenChat._(
      chat,
      lines: ChatLines(openedAt: now),
      acts: ChatActs(
        machine: machine,
        handle: handle,
        desk: desk,
        scroll: FcTranscriptController(),
        sounds: sounds,
        chat: chat,
        page: page,
        ref: ref,
      ),
    );
  }

  OpenChat._(this.chat, {required this.lines, required this.acts});

  final ChatRef chat;
  final ChatActs acts;
  final ChatLines lines;
  final LiveTexts texts = LiveTexts();

  ChatHandle get handle => acts.handle;

  /// Whether the user looks at it right now.
  set isVisible(bool value) {
    texts.isPaused = !value;
    if (value == acts.isLookedAt.value) return;
    acts.isLookedAt.value = value;
    handle.isVisible = value;
    if (!value) acts.desk.flush();
  }

  void close() {
    isVisible = false;
    acts.desk.close();
    texts.close();
    acts
      ..close()
      ..scroll.dispose();
    handle.close();
  }
}
