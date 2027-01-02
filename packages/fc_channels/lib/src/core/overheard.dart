import '../adapter/channel_event.dart';
import 'batcher.dart';
import 'chat_origin.dart';
import 'file_intake.dart';
import 'prompt_facts.dart';

/// The latest messages of groups that did not address the agent. Kept in memory
/// only, until the next message that does.
final class Overheard {
  static const int maxMessages = 20;

  /// The least recently used group is forgotten first.
  static const int _maxChats = 50;

  final Map<ChatKey, List<MessageReceived>> _chats = {};

  void add(MessageReceived message) {
    if (message.shownText.isEmpty && message.files.isEmpty) return;
    final key = keyOf(message.chat);
    final messages = _chats.remove(key) ?? [];
    _chats[key] = messages;
    if (messages.any((known) => known.id == message.id)) return;
    messages.add(message);
    if (messages.length > maxMessages) messages.removeAt(0);
    if (_chats.length > _maxChats) _chats.remove(_chats.keys.first);
  }

  /// Oldest first.
  List<MessageReceived> of(ChatRef chat) => [...?_chats[keyOf(chat)]];

  /// The agent has read [messages].
  void forget(ChatRef chat, List<MessageReceived> messages) {
    final key = keyOf(chat);
    final left = _chats[key]?..removeWhere(messages.contains);
    if (left?.isEmpty ?? false) _chats.remove(key);
  }
}

/// The files are only named. Nobody asked the agent to look at them, and
/// loading them would cost the data of the owner.
OverheardMessage quoteOf(MessageReceived message) => (
  author: shortLabel(message.sender),
  text: [
    for (final file in message.files)
      '[a file you have not seen: ${describeFile(file)}]',
    if (message.shownText.isNotEmpty) message.shownText,
  ].join(' '),
);
