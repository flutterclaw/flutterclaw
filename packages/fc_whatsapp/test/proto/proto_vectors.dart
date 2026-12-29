import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Bytes that the generated code of the reference wrote, by the group and the
/// name of the message.
final Map<String, Object?> protoVectors = jsonDecode(
  File('test/vectors/proto_messages.json').readAsStringSync(),
) as Map<String, Object?>;

Uint8List protoVector(String name, {String group = 'messages'}) => base64Decode(
  (protoVectors[group]! as Map<String, Object?>)[name]! as String,
);

/// The bytes with which the vectors fill their keys and hashes.
Uint8List patternBytes(int length, [int step = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => i * step + step));
