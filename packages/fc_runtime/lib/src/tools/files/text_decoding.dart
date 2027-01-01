import 'dart:convert';
import 'dart:typed_data';

import 'content_type.dart';
import 'documents/rich_text.dart' show westernCharacter;

/// Text read from a file, and how it was stored.
typedef DecodedText = ({String text, String encoding});

/// The text in [bytes], or null when they are something else, whatever their
/// name or the sender says.
///
/// UTF-8, UTF-16 with a byte order mark, and Windows-1252 for old files, which
/// spreadsheet programs still write. With [isCut] the bytes are only the
/// beginning of a file and can end in the middle of a character.
DecodedText? decodeText(Uint8List bytes, {bool isCut = false}) {
  if (bytes.length > 1 && bytes[0] == 0xff && bytes[1] == 0xfe) {
    return (text: _utf16(bytes, Endian.little), encoding: 'UTF-16');
  }
  if (bytes.length > 1 && bytes[0] == 0xfe && bytes[1] == 0xff) {
    return (text: _utf16(bytes, Endian.big), encoding: 'UTF-16');
  }
  if (looksBinary(bytes)) return null;
  final whole = isCut ? _withoutHalfCharacter(bytes) : bytes;
  try {
    return (text: utf8.decode(whole), encoding: 'UTF-8');
  } on FormatException {
    return (text: decodeWestern(bytes), encoding: 'Windows-1252');
  }
}

Uint8List _withoutHalfCharacter(Uint8List bytes) {
  for (var back = 1; back <= 4 && back <= bytes.length; back++) {
    final byte = bytes[bytes.length - back];
    if (byte < 0x80) break;
    if (byte < 0xc0) continue;
    final needed = byte >= 0xf0
        ? 4
        : byte >= 0xe0
        ? 3
        : 2;
    if (needed > back) {
      return Uint8List.sublistView(bytes, 0, bytes.length - back);
    }
    break;
  }
  return bytes;
}

/// Decodes the pieces of a file in UTF-16, of which [first] is the first one and
/// every other has an even number of bytes.
String Function(Uint8List piece) utf16DecoderOf(Uint8List first) {
  final order = first[0] == 0xff ? Endian.little : Endian.big;
  var isFirst = true;
  return (piece) {
    final start = isFirst ? 2 : 0;
    isFirst = false;
    return _utf16(piece, order, start: start);
  };
}

String _utf16(Uint8List bytes, Endian order, {int start = 2}) {
  final data = ByteData.sublistView(bytes);
  return String.fromCharCodes([
    for (var i = start; i + 1 < bytes.length; i += 2) data.getUint16(i, order),
  ]);
}

String decodeWestern(Uint8List bytes) {
  final out = StringBuffer();
  for (final byte in bytes) {
    out.write(westernCharacter(byte));
  }
  return out.toString();
}
