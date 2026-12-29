import 'dart:typed_data';

import 'message.dart';
import 'message_media.dart';
import 'proto_reader.dart';
import 'proto_writer.dart';

/// The bytes with which an answer repeats [message]: its content alone, without
/// what lies around it and without what it answers itself.
///
/// It works on the bytes, so that the parts this app does not understand are
/// repeated as well.
Uint8List quoteOf(Message message) {
  final reader = ProtoReader(message.content.toBytes());
  while (reader.moveNext()) {
    if (_besides.contains(reader.field)) continue;
    if (reader.field == 1) return reader.raw();
    return (ProtoWriter()..bytes(
          reader.field,
          _withoutContext(reader.field, reader.message()),
        ))
        .toBytes();
  }
  return Uint8List(0);
}

/// The key for a group and the context for the devices.
const _besides = {2, 15, 35};

/// Where the context of a part is, if not where most have it.
const _contexts = {
  28: 7,
  29: 3,
  39: 4,
  43: 3,
  48: 15,
  49: 5,
  60: 5,
  64: 5,
  75: 1,
  111: 5,
};

Uint8List _withoutContext(int field, ProtoReader part) {
  final context = _contexts[field] ?? MediaKind.context;
  final kept = ProtoWriter();
  while (part.moveNext()) {
    // The clients leave the sound of a sticker out as well.
    final isSound = field == MediaKind.sticker.field && part.field == 26;
    if (part.field != context && !isSound) kept.raw(part.raw());
  }
  return kept.toBytes();
}
