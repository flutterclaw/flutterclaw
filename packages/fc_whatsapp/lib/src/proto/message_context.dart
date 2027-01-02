import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'message_association.dart';
import 'proto_reader.dart';
import 'proto_writer.dart';

/// How a message names another one, from the view of whoever wrote it.
@immutable
final class MessageKey {
  const MessageKey({this.chat, this.isFromMe, this.id, this.sender});

  factory MessageKey.read(ProtoReader reader) {
    String? chat;
    bool? isFromMe;
    String? id;
    String? sender;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          chat = reader.text();
        case 2:
          isFromMe = reader.boolean();
        case 3:
          id = reader.text();
        case 4:
          sender = reader.text();
      }
    }
    return MessageKey(chat: chat, isFromMe: isFromMe, id: id, sender: sender);
  }

  final String? chat;
  final bool? isFromMe;
  final String? id;

  /// Only in a group.
  final String? sender;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, chat)
            ..boolean(2, isFromMe)
            ..text(3, id)
            ..text(4, sender))
          .toBytes();
}

/// What surrounds the content of a message: what it answers, whom it mentions and
/// where it comes from.
@immutable
final class ContextInfo {
  const ContextInfo({
    this.quotedId,
    this.quotedSender,
    this.quotedMessage,
    this.quotedChat,
    this.mentions = const [],
    this.forwardingScore,
    this.isForwarded,
    this.expiration,
    this.expirationSetAt,
    this.mentionsEverybody,
  });

  factory ContextInfo.read(ProtoReader reader) {
    String? quotedId;
    String? quotedSender;
    Uint8List? quotedMessage;
    String? quotedChat;
    final mentions = <String>[];
    int? forwardingScore;
    bool? isForwarded;
    int? expiration;
    int? expirationSetAt;
    bool? mentionsEverybody;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          quotedId = reader.text();
        case 2:
          quotedSender = reader.text();
        case 3:
          quotedMessage = reader.bytes();
        case 4:
          quotedChat = reader.text();
        case 15:
          mentions.addCapped(reader.text(), maxMentions);
        case 21:
          forwardingScore = reader.uint32();
        case 22:
          isForwarded = reader.boolean();
        case 25:
          expiration = reader.uint32();
        case 26:
          expirationSetAt = reader.integer();
        case 70:
          mentionsEverybody = reader.uint32() != 0;
      }
    }
    return ContextInfo(
      quotedId: quotedId,
      quotedSender: quotedSender,
      quotedMessage: quotedMessage,
      quotedChat: quotedChat,
      mentions: mentions,
      forwardingScore: forwardingScore,
      isForwarded: isForwarded,
      expiration: expiration,
      expirationSetAt: expirationSetAt,
      mentionsEverybody: mentionsEverybody,
    );
  }

  /// A group has at most this many members.
  static const maxMentions = 1024;

  final String? quotedId;
  final String? quotedSender;

  /// The bytes of the `Message` it answers. They are read when somebody wants
  /// them, because each quote can have another one in it.
  final Uint8List? quotedMessage;

  /// Only when the quoted message is from another chat.
  final String? quotedChat;

  /// The addresses of the people the text mentions.
  final List<String> mentions;
  final int? forwardingScore;
  final bool? isForwarded;

  /// The seconds after which the messages of the chat disappear, and when that
  /// was set.
  final int? expiration;
  final int? expirationSetAt;

  /// Whether the text mentions all members of a group at once.
  final bool? mentionsEverybody;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, quotedId)
            ..text(2, quotedSender)
            ..bytes(3, quotedMessage)
            ..text(4, quotedChat)
            ..texts(15, mentions)
            ..integer(21, forwardingScore)
            ..boolean(22, isForwarded)
            ..integer(25, expiration)
            ..integer(26, expirationSetAt)
            ..boolean(70, mentionsEverybody))
          .toBytes();
}

/// What stands beside the content of a message and is for the devices only.
@immutable
final class MessageContextInfo {
  const MessageContextInfo({
    this.devices,
    this.devicesVersion,
    this.secret,
    this.padding,
    this.reportingTokenVersion,
    this.association,
  });

  factory MessageContextInfo.read(ProtoReader reader) {
    DeviceListMetadata? devices;
    int? devicesVersion;
    Uint8List? secret;
    Uint8List? padding;
    int? reportingTokenVersion;
    MessageAssociation? association;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          devices = DeviceListMetadata.read(reader.message());
        case 2:
          devicesVersion = reader.integer();
        case 3:
          secret = reader.bytes();
        case 4:
          padding = reader.bytes();
        case 8:
          reportingTokenVersion = reader.integer();
        case 10:
          association = MessageAssociation.read(reader.message());
      }
    }
    return MessageContextInfo(
      devices: devices,
      devicesVersion: devicesVersion,
      secret: secret,
      padding: padding,
      reportingTokenVersion: reportingTokenVersion,
      association: association,
    );
  }

  final DeviceListMetadata? devices;
  final int? devicesVersion;

  /// 32 bytes, from which the keys for votes, reports and the like are made.
  final Uint8List? secret;
  final Uint8List? padding;
  final int? reportingTokenVersion;
  final MessageAssociation? association;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, devices?.toBytes())
            ..integer(2, devicesVersion)
            ..bytes(3, secret)
            ..bytes(4, padding)
            ..integer(8, reportingTokenVersion)
            ..bytes(10, association?.toBytes()))
          .toBytes();
}

/// Which devices the sender knew about, on both sides.
@immutable
final class DeviceListMetadata {
  const DeviceListMetadata({
    this.senderKeyHash,
    this.senderTimestamp,
    this.senderKeyIndexes = const [],
    this.recipientKeyHash,
    this.recipientTimestamp,
    this.recipientKeyIndexes = const [],
  });

  factory DeviceListMetadata.read(ProtoReader reader) {
    Uint8List? senderKeyHash;
    int? senderTimestamp;
    final senderKeyIndexes = <int>[];
    Uint8List? recipientKeyHash;
    int? recipientTimestamp;
    final recipientKeyIndexes = <int>[];
    void add(List<int> indexes) {
      for (final index in reader.integers()) {
        indexes.addCapped(index, maxIndexes);
      }
    }

    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          senderKeyHash = reader.bytes();
        case 2:
          senderTimestamp = reader.integer();
        case 3:
          add(senderKeyIndexes);
        case 8:
          recipientKeyHash = reader.bytes();
        case 9:
          recipientTimestamp = reader.integer();
        case 10:
          add(recipientKeyIndexes);
      }
    }
    return DeviceListMetadata(
      senderKeyHash: senderKeyHash,
      senderTimestamp: senderTimestamp,
      senderKeyIndexes: senderKeyIndexes,
      recipientKeyHash: recipientKeyHash,
      recipientTimestamp: recipientTimestamp,
      recipientKeyIndexes: recipientKeyIndexes,
    );
  }

  /// Far more than the devices an account may have.
  static const maxIndexes = 1024;

  final Uint8List? senderKeyHash;
  final int? senderTimestamp;
  final List<int> senderKeyIndexes;
  final Uint8List? recipientKeyHash;
  final int? recipientTimestamp;
  final List<int> recipientKeyIndexes;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, senderKeyHash)
            ..integer(2, senderTimestamp)
            ..packed(3, senderKeyIndexes)
            ..bytes(8, recipientKeyHash)
            ..integer(9, recipientTimestamp)
            ..packed(10, recipientKeyIndexes))
          .toBytes();
}
