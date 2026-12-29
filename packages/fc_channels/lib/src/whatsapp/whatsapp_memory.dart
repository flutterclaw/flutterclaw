import 'package:fc_whatsapp/fc_whatsapp.dart';

import 'whatsapp_events.dart';

/// What the adapter knows about the last messages, and only in memory: which of
/// them can be quoted, and which nobody was told are read.
final class WhatsAppMemory {
  /// Everything in here comes from outside, so it is limited.
  static const int _maxMessages = 200;
  static const int _maxUnread = 200;
  static const int _maxChats = 100;

  final Map<String, WaQuoted> _messages = {};
  final Map<WaChatId, List<WaMessageKey>> _unread = {};

  /// Notes a message that the core has taken.
  void note(WaMessage message, WaChatId chat, {required bool isUnread}) {
    final WaMessage(:key) = message;
    if (_messages.length >= _maxMessages) {
      _messages.remove(_messages.keys.first);
    }
    _messages[_name(key.id, key.sender)] = WaQuoted(
      key: key,
      text: message.text,
    );
    if (!isUnread) return;
    final unread = _unread.remove(chat) ?? [];
    if (unread.length >= _maxUnread) unread.removeAt(0);
    unread.add(key);
    if (_unread.length >= _maxChats) _unread.remove(_unread.keys.first);
    _unread[chat] = unread;
  }

  /// The message that a reply in [chat] answers.
  WaQuoted? quote(String? replyTo, WaChatId chat) {
    final key = keyOfReply(replyTo, chat);
    if (key == null) return null;
    return _messages[_name(key.id, key.sender)] ?? WaQuoted(key: key);
  }

  /// Takes the messages of [chat] out that the other side may now know as read:
  /// all of a direct chat, and in a group only the one that is answered.
  List<WaMessageKey> takeRead(WaChatId chat, {String? replyTo}) {
    if (!chat.isGroup) return _unread.remove(chat) ?? const [];
    final answered = keyOfReply(replyTo, chat);
    final unread = _unread[chat];
    if (answered == null || unread == null) return const [];
    final at = unread.indexWhere(
      (key) => key.id == answered.id && key.sender == answered.sender,
    );
    if (at < 0) return const [];
    final key = unread.removeAt(at);
    if (unread.isEmpty) _unread.remove(chat);
    return [key];
  }

  static String _name(String id, WaChatId sender) =>
      replyIdOf(WaMessageKey(chat: const WaChatId(''), id: id, sender: sender));
}
