import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'proto_reader.dart';
import 'proto_writer.dart';

/// How a message belongs to another one, its parent.
@immutable
final class MessageAssociation {
  const MessageAssociation({required this.kind, required this.parentId});

  factory MessageAssociation.read(ProtoReader reader) {
    var kind = 0;
    String? parentId;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          kind = reader.integer();
        case 2:
          final key = reader.message();
          while (key.moveNext()) {
            if (key.field == 3) parentId = key.text();
          }
      }
    }
    return MessageAssociation(kind: kind, parentId: parentId);
  }

  /// The same picture or video once more: in HD, in another format, or as a
  /// small preview.
  static const Set<int> _copies = {5, 10, 19, 21, 22, 23, 24, 25, 26};

  /// The cover of an event, the pictures of a poll and the marks on a sticker.
  static const Set<int> _parts = {3, 4, 7, 11};

  /// As the protocol numbers them. Pictures of an album and motion photos are
  /// messages like any other.
  final int kind;
  final String? parentId;

  bool get isCopy => _copies.contains(kind);

  /// Whether it only shows something of its parent and says nothing itself.
  bool get isPart => _parts.contains(kind);

  Uint8List toBytes() =>
      (ProtoWriter()
            ..integer(1, kind)
            ..bytes(2, (ProtoWriter()..text(3, parentId)).toBytes()))
          .toBytes();
}
