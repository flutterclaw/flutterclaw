import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../api/messages.dart';
import '../wire/address.dart';
import 'latest.dart';

/// How a message was addressed, and what a reply to it repeats.
@immutable
final class RecentMessage {
  const RecentMessage({
    required this.chat,
    required this.sender,
    this.quote,
    this.expiration,
    this.isByHand = false,
  });

  /// As the stanza had them, without a device.
  final WaAddress chat;
  final WaAddress sender;

  /// The bytes of a `Message`. Null when they are too many to keep.
  final Uint8List? quote;
  final int? expiration;

  /// Whether the sender wrote it, and neither forwarded it nor left it to an
  /// agent.
  final bool isByHand;
}

/// The last messages of all chats.
///
/// The rest of the app knows people by their number, and the server may want them
/// as they were in the message. Only in memory: whoever answers does it soon, and
/// without this a reply still works.
final class RecentMessages {
  static const _most = 400;
  static const _longestQuote = 32 << 10;

  final Latest<(String, WaChatId), RecentMessage> _messages = Latest(_most);

  /// After how many seconds the messages of a chat disappear, as the last one
  /// said.
  final Latest<WaChatId, int?> _expirations = Latest(_most);

  void note(WaMessageKey key, RecentMessage message) {
    final quote = message.quote;
    _messages[(key.id, key.sender)] = RecentMessage(
      chat: message.chat,
      sender: message.sender,
      quote: quote == null || quote.length > _longestQuote ? null : quote,
      isByHand: message.isByHand,
    );
    _expirations[key.chat] = message.expiration;
  }

  RecentMessage? find(WaMessageKey key) => _messages[(key.id, key.sender)];

  int? expirationOf(WaChatId chat) => _expirations[chat];
}
