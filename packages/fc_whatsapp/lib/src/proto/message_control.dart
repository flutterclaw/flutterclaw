import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'message_context.dart';
import 'proto_reader.dart';
import 'proto_writer.dart';

/// What a [ProtocolPart] is about.
abstract final class ProtocolKind {
  /// The sender takes a message back for everybody.
  static const revoke = 0;

  /// The messages of the chat disappear after another time from now on.
  static const expiration = 3;
  static const historySync = 5;
  static const appStateKeys = 6;
  static const appStateKeyRequest = 7;
  static const sharePhoneNumber = 11;
  static const edit = 14;
  static const peerRequest = 16;
  static const peerAnswer = 17;
  static const lidMapping = 22;
}

/// A message for the clients and not for people: a message was taken back or
/// edited, or the devices of an account talk with each other.
@immutable
final class ProtocolPart {
  const ProtocolPart({
    this.kind,
    this.key,
    this.expiration,
    this.expirationSetAt,
    this.historySync,
    this.editedMessage,
    this.at,
    this.peerRequest,
    this.peerAnswer,
    this.lidMapping,
  });

  factory ProtocolPart.read(ProtoReader reader) {
    int? kind;
    MessageKey? key;
    int? expiration;
    int? expirationSetAt;
    Uint8List? historySync;
    Uint8List? editedMessage;
    int? at;
    Uint8List? peerRequest;
    Uint8List? peerAnswer;
    Uint8List? lidMapping;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          key = MessageKey.read(reader.message());
        case 2:
          kind = reader.integer();
        case 4:
          expiration = reader.uint32();
        case 5:
          expirationSetAt = reader.integer();
        case 6:
          historySync = reader.bytes();
        case 14:
          editedMessage = reader.bytes();
        case 15:
          at = reader.integer();
        case 16:
          peerRequest = reader.bytes();
        case 17:
          peerAnswer = reader.bytes();
        case 23:
          final mapping = reader.message();
          while (mapping.moveNext()) {
            if (mapping.field == 1) lidMapping = mapping.bytes();
          }
      }
    }
    return ProtocolPart(
      kind: kind,
      key: key,
      expiration: expiration,
      expirationSetAt: expirationSetAt,
      historySync: historySync,
      editedMessage: editedMessage,
      at: at,
      peerRequest: peerRequest,
      peerAnswer: peerAnswer,
      lidMapping: lidMapping,
    );
  }

  /// See [ProtocolKind]. Null when the sender did not say it, which must not be
  /// taken for a message that is taken back.
  final int? kind;

  /// The message it is about.
  final MessageKey? key;

  /// Seconds, and seconds since 1970.
  final int? expiration;
  final int? expirationSetAt;

  /// The bytes of the messages this package does not read.
  final Uint8List? historySync;
  final Uint8List? peerRequest;
  final Uint8List? peerAnswer;
  final Uint8List? lidMapping;

  /// The bytes of the `Message` that replaces the one of [key].
  final Uint8List? editedMessage;

  /// Milliseconds since 1970.
  final int? at;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, key?.toBytes())
            ..integer(2, kind)
            ..integer(4, expiration)
            ..integer(5, expirationSetAt)
            ..bytes(6, historySync)
            ..bytes(14, editedMessage)
            ..integer(15, at)
            ..bytes(16, peerRequest)
            ..bytes(17, peerAnswer)
            ..bytes(
              23,
              lidMapping == null
                  ? null
                  : (ProtoWriter()..bytes(1, lidMapping)).toBytes(),
            ))
          .toBytes();
}

/// What a device sends to the other devices of its own account: a message and
/// the chat it belongs to.
@immutable
final class DeviceSentPart {
  const DeviceSentPart({this.chat, this.message, this.participantsHash});

  factory DeviceSentPart.read(ProtoReader reader) {
    String? chat;
    Uint8List? message;
    String? participantsHash;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          chat = reader.text();
        case 2:
          message = reader.bytes();
        case 3:
          participantsHash = reader.text();
      }
    }
    return DeviceSentPart(
      chat: chat,
      message: message,
      participantsHash: participantsHash,
    );
  }

  final String? chat;

  /// The bytes of a `Message`.
  final Uint8List? message;
  final String? participantsHash;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, chat)
            ..bytes(2, message)
            ..text(3, participantsHash))
          .toBytes();
}

/// The key with which the sender encrypts for a group from now on.
@immutable
final class GroupKeyPart {
  const GroupKeyPart({this.group, this.distribution});

  factory GroupKeyPart.read(ProtoReader reader) {
    String? group;
    Uint8List? distribution;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          group = reader.text();
        case 2:
          distribution = reader.bytes();
      }
    }
    return GroupKeyPart(group: group, distribution: distribution);
  }

  final String? group;

  /// The message of Signal with the key.
  final Uint8List? distribution;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, group)
            ..bytes(2, distribution))
          .toBytes();
}
