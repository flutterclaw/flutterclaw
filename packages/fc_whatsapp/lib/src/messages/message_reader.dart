import 'dart:typed_data';

import '../api/messages.dart';
import '../people/group_book.dart';
import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_context.dart';
import '../proto/message_quote.dart';
import '../wire/address.dart';
import 'agent_mark.dart';
import 'message_words.dart';
import 'opened_message.dart';
import 'recent_messages.dart';

/// Whether [message] is something that a person said, and not a reaction, a vote,
/// a change of an older message or a word between devices.
bool isForPeople(Message message) {
  final isEdit = message.wrappers.contains(MessageWrapper.edited);
  final content = message.content;
  if (isEdit || content.protocol != null || content.reaction != null) {
    return false;
  }
  return content.media != null || wordsOf(content).isNotEmpty;
}

/// Turns decrypted messages into those that the rest of the app knows.
final class MessageReader {
  MessageReader(this._line, this._groups, this._recent);

  final WaLine _line;
  final GroupBook _groups;
  final RecentMessages _recent;

  Future<WaMessage> read(OpenedMessage opened) async {
    final OpenedMessage(:chat, :sender, :message) = opened;
    final title = chat.isGroup ? await _groups.titleOf(chat) : null;
    final key = WaMessageKey(
      chat: _line.shown(chat).chatId,
      id: opened.id,
      sender: _line.shown(sender).chatId,
      isOurs: _line.isOurs(sender),
    );
    final context = message.content.context;
    _recent.note(
      key,
      RecentMessage(
        chat: chat,
        sender: sender.bare,
        quote: quoteOf(message),
        expiration: context?.expiration,
      ),
    );
    final file = fileIn(message);
    final words = wordsOf(message);
    return WaMessage(
      key: key,
      at: opened.at,
      senderName: opened.name,
      senderAliases: _idsOf(sender)..remove(key.sender),
      chatTitle: title,
      text: file == null && words.isEmpty
          ? '[A file that cannot be opened]'
          : words,
      files: [?file],
      quoted: context == null ? null : _quoted(context, key.chat),
      mentions: {
        for (final jid in context?.mentions ?? const <String>[])
          if (WaAddress.tryParse(jid) case final person? when person.isPerson)
            ..._idsOf(person),
      },
      isForwarded:
          (context?.isForwarded ?? false) ||
          (context?.forwardingScore ?? 0) > 0,
      isFromThisDevice:
          key.isOurs &&
          (_line.isThisDevice(sender) || _line.db.sent.contains(opened.id)),
      isFromAgent: isMarked(message),
      isOld: opened.isOld,
    );
  }

  WaQuoted? _quoted(ContextInfo context, WaChatId chat) {
    final id = context.quotedId;
    final sender = WaAddress.tryParse(context.quotedSender);
    if (id == null || id.isEmpty || sender == null || !sender.isPerson) {
      return null;
    }
    final isOurs = _line.isOurs(sender);
    final raw = context.quotedMessage;
    return WaQuoted(
      key: WaMessageKey(
        chat: chat,
        id: id,
        sender: _line.shown(sender).chatId,
        isOurs: isOurs,
      ),
      text: _textOf(raw),
      raw: raw,
      isFromThisDevice: isOurs && _line.db.sent.contains(id),
    );
  }

  /// The sender of a reply writes what it repeats, which can be anything.
  static String _textOf(Uint8List? quote) {
    if (quote == null) return '';
    try {
      return wordsOf(Message.fromBytes(quote));
    } on FormatException {
      return '';
    }
  }

  /// All ids of a person: the number and the LID, as far as they are known.
  Set<WaChatId> _idsOf(WaAddress person) => {
    _line.shown(person).chatId,
    _line.db.people.mainOf(person).chatId,
    person.chatId,
  };
}
