import 'package:fc_client/fc_client.dart' show ChatMessage;

/// For what was written in two places, such as a draft and what was said in a
/// talk.
extension FollowedBy on ChatMessage {
  /// This and [next] in one message.
  ChatMessage followedBy(ChatMessage next) {
    final texts = [text, next.text].where((text) => text.trim().isNotEmpty);
    final ids = {for (final file in files) file.id};
    return ChatMessage(
      text: texts.join('\n\n'),
      files: [
        ...files,
        for (final file in next.files)
          if (!ids.contains(file.id)) file,
      ],
    );
  }
}
