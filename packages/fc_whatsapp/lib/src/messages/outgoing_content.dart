import '../api/messages.dart';
import '../crypto/primitives.dart';
import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_context.dart';
import '../proto/message_media.dart';
import '../proto/message_parts.dart';
import '../wire/address.dart';
import 'agent_mark.dart';
import 'recent_messages.dart';

/// Makes the messages that this device sends.
///
/// `usesLid` says how the chat names people: with a number that a group does not
/// know, a quote or a mention would point to nobody.
final class OutgoingContent {
  OutgoingContent(this._line, this._recent);

  final WaLine _line;
  final RecentMessages _recent;

  Message of(
    WaOutgoing outgoing, {
    required WaAddress chat,
    required bool usesLid,
    MediaMessage? media,
  }) {
    var text = outgoing.text;
    final mentions = <String>[];
    for (final id in outgoing.mentions) {
      final person = WaAddress.tryParse(id.value);
      if (person == null || !person.isPerson) continue;
      final named = _line.inForm(person.bare, isLid: usesLid);
      mentions.add(named.jid);
      text = text.replaceAll('@${person.user}', '@${named.user}');
    }
    final context = _context(outgoing.quoted, mentions, chat, usesLid);
    final info = MessageContextInfo(
      secret: _line.isOurs(chat) ? markedSecret() : randomBytes(32),
    );
    if (media != null) {
      return Message(
        media: media.withText(text.isEmpty ? null : text, context),
        contextInfo: info,
      );
    }
    return context == null
        ? Message(text: text, contextInfo: info)
        : Message(
            extendedText: ExtendedText(text: text, context: context),
            contextInfo: info,
          );
  }

  Message reaction(
    WaMessageKey key,
    String emoji, {
    required WaAddress chat,
    required bool usesLid,
  }) {
    final sender = _senderOf(key, usesLid);
    return Message(
      reaction: ReactionPart(
        key: MessageKey(
          chat: (_recent.find(key)?.chat ?? chat).jid,
          isFromMe: key.isOurs || (sender != null && _line.isOurs(sender)),
          id: key.id,
          sender: chat.isGroup ? sender?.jid : null,
        ),
        emoji: emoji,
        sentAt: _line.clock.now().millisecondsSinceEpoch,
      ),
    );
  }

  ContextInfo? _context(
    WaQuoted? quoted,
    List<String> mentions,
    WaAddress chat,
    bool usesLid,
  ) {
    final expiration = _recent.expirationOf(_line.shown(chat).chatId);
    final disappears = expiration != null && expiration > 0;
    if (quoted == null && mentions.isEmpty && !disappears) return null;
    final known = quoted == null ? null : _recent.find(quoted.key);
    return ContextInfo(
      quotedId: quoted?.key.id,
      quotedSender: quoted == null ? null : _senderOf(quoted.key, usesLid)?.jid,
      quotedMessage: quoted == null
          ? null
          : quoted.raw ?? known?.quote ?? Message(text: quoted.text).toBytes(),
      mentions: mentions,
      expiration: disappears ? expiration : null,
    );
  }

  /// Whoever wrote the message, in the form that its chat has.
  WaAddress? _senderOf(WaMessageKey key, bool usesLid) {
    if (_recent.find(key)?.sender case final sender?) return sender;
    final person = WaAddress.tryParse(key.sender.value);
    if (person == null || !person.isPerson) return null;
    return _line.inForm(person.bare, isLid: usesLid);
  }
}

extension OutgoingForm on WaOutgoing {
  /// Whether it names people, for which a group has a form of its own.
  bool get needsForm => quoted != null || mentions.isNotEmpty;
}
