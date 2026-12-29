import 'dart:typed_data';

import 'proto_reader.dart';
import 'proto_writer.dart';

/// A version is a message with up to five numbers, the most important one first.
List<int> readVersion(ProtoReader reader) {
  final numbers = List.filled(5, 0);
  var length = 0;
  while (reader.moveNext()) {
    if (reader.field > numbers.length) continue;
    numbers[reader.field - 1] = reader.uint32();
    if (reader.field > length) length = reader.field;
  }
  return numbers.sublist(0, length);
}

Uint8List writeVersion(List<int> version) {
  final writer = ProtoWriter();
  for (final (index, number) in version.indexed) {
    writer.integer(index + 1, number);
  }
  return writer.toBytes();
}
