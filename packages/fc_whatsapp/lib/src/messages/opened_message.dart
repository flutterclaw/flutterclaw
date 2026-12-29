import 'package:meta/meta.dart';

import '../proto/message.dart';
import '../proto/proto_reader.dart';
import '../proto/proto_writer.dart';
import '../store/inbox_store.dart';
import '../wire/address.dart';
import 'envelope.dart';

/// A message that was decrypted, with what of its envelope still matters.
@immutable
final class OpenedMessage {
  const OpenedMessage({
    required this.id,
    required this.chat,
    required this.sender,
    required this.at,
    required this.message,
    this.name,
    this.isOld = false,
  });

  /// [chat] can be another one than on the [envelope], in which the owner wrote
  /// on another device.
  OpenedMessage.from(Envelope envelope, this.chat, this.message)
    : id = envelope.id,
      sender = envelope.sender,
      at = envelope.at,
      name = envelope.name,
      isOld = envelope.isOld;

  /// What the inbox kept. Throws a [FormatException] when it is damaged.
  factory OpenedMessage.read(InboxEntry entry) {
    final reader = ProtoReader(entry.data);
    Message? message;
    String? name;
    var isOld = false;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          message = Message.fromBytes(reader.bytes());
        case 2:
          name = reader.text();
        case 3:
          isOld = reader.boolean();
      }
    }
    return OpenedMessage(
      id: entry.id,
      chat: entry.chat,
      sender: entry.sender,
      at: entry.at,
      message: message ?? (throw const FormatException('Inbox: no message')),
      name: name,
      isOld: isOld,
    );
  }

  final String id;
  final WaAddress chat;

  /// With the device.
  final WaAddress sender;
  final DateTime at;
  final Message message;
  final String? name;
  final bool isOld;

  InboxEntry toEntry() {
    final data =
        (ProtoWriter()
              ..bytes(1, message.toBytes())
              ..text(2, name)
              ..boolean(3, isOld))
            .toBytes();
    return InboxEntry(chat: chat, sender: sender, id: id, at: at, data: data);
  }
}
