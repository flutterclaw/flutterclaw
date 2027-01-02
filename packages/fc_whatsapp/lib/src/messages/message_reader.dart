import 'dart:typed_data';

import '../api/messages.dart';
import '../people/group_book.dart';
import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_context.dart';
import '../proto/message_parts.dart';
import '../proto/message_quote.dart';
import '../wire/address.dart';
import 'agent_mark.dart';
import 'message_words.dart';
import 'opened_message.dart';
import 'recent_messages.dart';

/// Whether [message] is something that a person said, and not a reaction, a vote,
/// a change of an older message, a part of one or a word between devices.
bool isForPeople(Message message) {
  final wrappers = message.wrappers;
  final isPart =
      wrappers.contains(MessageWrapper.edited) ||
      wrappers.contains(MessageWrapper.pollOptionImage);
  final content = message.content;
  if (isPart || content.protocol != null || content.reaction != null) {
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
    final isFromThisDevice =
        key.isOurs &&
        (_line.isThisDevice(sender) || _line.db.sent.contains(opened.id));
    if (message.content.reaction case ReactionPart(
      key: MessageKey(:final id?),
      :final emoji?,
    )) {
      return WaMessage(
        key: key,
        at: opened.at,
        senderName: opened.name,
        senderAliases: _idsOf(sender)..remove(key.sender),
        chatTitle: title,
        reaction: WaReaction(messageId: id, emoji: emoji),
        isFromThisDevice: isFromThisDevice,
        isOld: opened.isOld,
      );
    }
    final context = message.content.context;
    final isForwarded =
        (context?.isForwarded ?? false) || (context?.forwardingScore ?? 0) > 0;
    final isFromAgent = isMarked(message);
    _recent.note(
      key,
      RecentMessage(
        chat: chat,
        sender: sender.bare,
        quote: quoteOf(message),
        expiration: context?.expiration,
        isByHand: !isForwarded && !isFromAgent,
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
      isForwarded: isForwarded,
      isFromThisDevice: isFromThisDevice,
      isFromAgent: isFromAgent,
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
    final key = WaMessageKey(
      chat: chat,
      id: id,
      sender: _line.shown(sender).chatId,
      isOurs: isOurs,
    );
    // The id is the word of whoever answers, and must not open what was said in
    // another chat.
    final known = switch (_recent.find(key)) {
      final recent? when _line.shown(recent.chat).chatId == chat => recent,
      _ => null,
    };
    final raw = context.quotedMessage;
    final quoted = _opened(raw);
    final file =
        (quoted == null ? null : fileIn(quoted)) ??
        switch (_opened(known?.quote)) {
          final original? => fileIn(original),
          null => null,
        };
    return WaQuoted(
      key: key,
      text: quoted == null ? '' : wordsOf(quoted),
      raw: raw,
      files: [?file],
      isFromThisDevice: isOurs && _line.db.sent.contains(id),
      isByHand: known?.isByHand ?? false,
    );
  }

  /// The sender of a reply writes what it repeats, which can be anything.
  static Message? _opened(Uint8List? quote) {
    if (quote == null) return null;
    try {
      return Message.fromBytes(quote);
    } on FormatException {
      return null;
    }
  }

  /// All ids of a person: the number and the LID, as far as they are known.
  Set<WaChatId> _idsOf(WaAddress person) => {
    _line.shown(person).chatId,
    _line.db.people.mainOf(person).chatId,
    person.chatId,
  };
}
