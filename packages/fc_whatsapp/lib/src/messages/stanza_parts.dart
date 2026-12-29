import 'dart:convert';
import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../proto/message.dart';
import '../proto/message_control.dart';
import '../proto/message_media.dart';
import '../wire/address.dart';
import '../wire/node.dart';

/// Hides how long a message is: one to sixteen bytes that all say how many they
/// are.
Uint8List padded(Uint8List message) {
  final length = (randomBytes(1).single & 15) + 1;
  return Uint8List(message.length + length)
    ..setAll(0, message)
    ..fillRange(message.length, message.length + length, length);
}

/// The way back. Throws a [FormatException].
Uint8List unpadded(Uint8List bytes) {
  final length = bytes.isEmpty ? 0 : bytes.last;
  if (length < 1 || length > 16 || length > bytes.length) {
    throw const FormatException('WhatsApp: wrong padding');
  }
  return Uint8List.sublistView(bytes, 0, bytes.length - length);
}

/// How the server names what is in a message, which it cannot read.
String kindOf(Message message) {
  final content = message.content;
  if (content.reaction != null) return 'reaction';
  return content.media == null ? 'text' : 'media';
}

/// What [message] does to one that this device sent before, as the server wants to
/// know it. Null for a message that stands by itself.
String? changeOf(Message message) {
  final content = message.content;
  return switch (content.protocol?.kind) {
    ProtocolKind.edit => '1',
    ProtocolKind.revoke => '7',
    // A reaction without a sign takes the one before back.
    _ when content.reaction?.emoji?.isEmpty ?? false => '7',
    _ => null,
  };
}

/// The attributes of the encrypted parts of [message].
Map<String, String> encAttributes(Message message) {
  final content = message.content;
  final media = switch (content.media) {
    null => null,
    MediaMessage(kind: MediaKind.audio, isVoice: true) => 'ptt',
    MediaMessage(kind: MediaKind.video, isGif: true) => 'gif',
    // Its own `name` is the number of a field.
    MediaMessage(:final kind) => EnumName(kind).name,
  };
  return {
    'mediatype': ?media,
    // Nobody has to know about a change that cannot be read. The apps would show
    // that they wait for a message.
    if (content.reaction != null || changeOf(message) != null)
      'decrypt-fail': 'hide',
  };
}

WaNode encOf(
  String type,
  Uint8List bytes, {
  Map<String, String> attributes = const {},
}) => WaNode.bytes(
  'enc',
  bytes,
  attributes: {'v': '2', 'type': type, ...attributes},
);

/// By which the server sees whether the sender knows all [devices].
String participantsHash(Iterable<WaAddress> devices) {
  final names = [
    for (final device in devices)
      '${device.user}.0:${device.device}@${device.domain.server}',
  ]..sort();
  final hash = sha256Of(utf8.encode(names.join()));
  return '2:${base64.encode(Uint8List.sublistView(hash, 0, 6))}';
}
