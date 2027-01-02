import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// A person or a group, as `34600000000@s.whatsapp.net` or `1203…@g.us`.
///
/// Somebody whose number is not known is `…@lid`.
extension type const WaChatId(String value) {
  /// The chat with a number, of which only the digits count.
  factory WaChatId.ofNumber(String number) =>
      WaChatId('${number.replaceAll(RegExp('[^0-9]'), '')}@s.whatsapp.net');

  bool get isGroup => value.endsWith('@g.us');

  /// The digits of the number, or null for a group and an unknown number.
  String? get number => value.endsWith('@s.whatsapp.net')
      ? value.substring(0, value.indexOf('@'))
      : null;

  /// The same phone, if its number can be written in another way.
  WaChatId? get otherForm => switch (otherFormOfNumber(number ?? '')) {
    final other? => WaChatId.ofNumber(other),
    null => null,
  };
}

/// An id for a new message, as WhatsApp Web makes them.
String newWaMessageId([Random? random]) {
  final source = random ?? Random.secure();
  final tail = [
    for (var i = 0; i < 9; i++)
      source.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  return '3EB0${tail.toUpperCase()}';
}

/// What identifies a message.
@immutable
final class WaMessageKey {
  const WaMessageKey({
    required this.chat,
    required this.id,
    required this.sender,
    this.isOurs = false,
  });

  final WaChatId chat;
  final String id;
  final WaChatId sender;

  /// Whether the linked account wrote it, on this or another device.
  final bool isOurs;
}

/// A message that arrived.
@immutable
final class WaMessage {
  const WaMessage({
    required this.key,
    required this.at,
    this.senderName,
    this.senderAliases = const {},
    this.chatTitle,
    this.text = '',
    this.files = const [],
    this.quoted,
    this.reaction,
    this.mentions = const {},
    this.isForwarded = false,
    this.isFromThisDevice = false,
    this.isFromAgent = false,
    this.isOld = false,
  });

  final WaMessageKey key;

  /// According to the server.
  final DateTime at;

  /// The name the sender gave themselves.
  final String? senderName;

  /// Other ids of the sender: WhatsApp has two for most people.
  final Set<WaChatId> senderAliases;

  /// The name of a group.
  final String? chatTitle;

  /// What was written, or a line that describes a place, a contact, a poll or a
  /// sticker.
  final String text;
  final List<WaFile> files;
  final WaQuoted? quoted;

  /// Set when nothing was said, and only an emoji put on a message that this
  /// client wrote.
  final WaReaction? reaction;

  /// All ids of the people it mentions.
  final Set<WaChatId> mentions;
  final bool isForwarded;

  /// An echo of what [WaMessage.key] `send` of this client wrote.
  final bool isFromThisDevice;

  /// Another phone with this app wrote it into the chat of the account with itself.
  /// Two agents that answered each other there would not stop.
  final bool isFromAgent;

  /// It waited at the server while there was no connection.
  final bool isOld;
}

/// An emoji that somebody put on a message of this client.
@immutable
final class WaReaction {
  const WaReaction({required this.messageId, required this.emoji});

  final String messageId;
  final String emoji;
}

/// The message somebody replies to.
@immutable
final class WaQuoted {
  const WaQuoted({
    required this.key,
    this.text = '',
    this.raw,
    this.files = const [],
    this.isFromThisDevice = false,
    this.isByHand = false,
  });

  final WaMessageKey key;
  final String text;

  /// What a reply has to repeat.
  final Uint8List? raw;

  /// What came with it, by the word of whoever answers it.
  final List<WaFile> files;

  /// Whether this client wrote it.
  final bool isFromThisDevice;

  /// Whether its sender is known to have written it. A quote does not say that it
  /// was forwarded, so this takes the message itself: it is false for one that
  /// did not arrive lately.
  final bool isByHand;
}

enum WaFileKind { image, video, audio, voice, document, sticker }

/// A file at the servers of WhatsApp.
@immutable
final class WaFile {
  const WaFile({
    required this.kind,
    required this.mimeType,
    required this.key,
    required this.path,
    required this.hash,
    required this.encryptedHash,
    this.url,
    this.name,
    this.bytes,
    this.seconds,
  });

  final WaFileKind kind;
  final String mimeType;
  final Uint8List key;
  final String path;
  final String? url;

  /// SHA-256 of the content, and of what the server has.
  final Uint8List hash;
  final Uint8List encryptedHash;
  final String? name;

  /// The size as the sender says it.
  final int? bytes;
  final int? seconds;
}

/// The file is not at the servers any more, or it is not what was sent.
final class WaFileGone implements Exception {
  const WaFileGone({this.isDamaged = false});

  final bool isDamaged;

  @override
  String toString() => 'WaFileGone${isDamaged ? ' (damaged)' : ''}';
}

/// A message to send: text, or one file with an optional text below.
@immutable
final class WaOutgoing {
  const WaOutgoing({
    required this.id,
    this.text = '',
    this.file,
    this.quoted,
    this.mentions = const {},
  });

  /// Made with [newWaMessageId].
  final String id;

  /// With the marks of WhatsApp: `*bold*`, `_italic_`, `~strike~`.
  final String text;
  final WaUpload? file;
  final WaQuoted? quoted;
  final Set<WaChatId> mentions;
}

@immutable
final class WaUpload {
  const WaUpload({
    required this.kind,
    required this.mimeType,
    required this.content,
    this.name,
    this.seconds,
    this.width,
    this.height,
    this.thumbnail,
  });

  final WaFileKind kind;
  final String mimeType;
  final Uint8List content;
  final String? name;
  final int? seconds;
  final int? width;
  final int? height;

  /// A small JPEG.
  final Uint8List? thumbnail;
}

@immutable
final class WaSent {
  const WaSent({required this.key, required this.at});

  final WaMessageKey key;
  final DateTime at;
}

enum WaRefusal {
  /// There was no connection, and nothing left the phone.
  offline,

  /// It left, and no answer came.
  unknown,

  /// The person or group does not exist, or nobody in it could be reached.
  noRecipient,

  /// WhatsApp does not let this account write to somebody it does not know.
  notAllowed,

  /// This account sent too much in a short time.
  tooMany,

  /// The file could not be uploaded.
  upload,

  /// The server refused it for another reason.
  refused,
}

final class WaNotSent implements Exception {
  const WaNotSent(this.why, {this.code});

  final WaRefusal why;
  final int? code;

  @override
  String toString() =>
      'WaNotSent: ${why.name}${code == null ? '' : ' ($code)'}';
}
