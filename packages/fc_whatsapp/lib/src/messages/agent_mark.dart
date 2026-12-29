import 'dart:convert';
import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../proto/message.dart';

/// The random bytes that belong to a message, for one in the chat with oneself. By
/// them another phone with this app knows that no person wrote it.
///
/// The old and the new phone of somebody can both be linked to their number, and
/// each would take the answers of the other one for new questions, for ever.
///
/// The last eight of the 32 bytes follow from the others. They are encrypted like
/// the text, so the server sees no difference. What goes to other people has no
/// mark: their apps have no need to know what wrote it.
Uint8List markedSecret() {
  final secret = randomBytes(32);
  return secret..setAll(_random, _markOf(secret));
}

/// Whether [message] has a [markedSecret].
bool isMarked(Message message) {
  final secret = (message.contextInfo ?? message.content.contextInfo)?.secret;
  return secret != null &&
      secret.length == 32 &&
      constantTimeEquals(
        Uint8List.sublistView(secret, _random),
        _markOf(secret),
      );
}

const _random = 24;
final Uint8List _key = utf8.encode('FlutterClaw agent');

Uint8List _markOf(Uint8List secret) => Uint8List.sublistView(
  hmacSha256(_key, Uint8List.sublistView(secret, 0, _random)),
  0,
  32 - _random,
);
