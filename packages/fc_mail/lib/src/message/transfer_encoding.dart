import 'dart:convert';
import 'dart:typed_data';

/// Reads base64 as it arrives in mail: with line breaks and other characters in
/// between, and cut off anywhere.
Uint8List decodeBase64(List<int> text) {
  final out = Uint8List(text.length * 3 ~/ 4 + 3);
  var length = 0;
  var bits = 0;
  var count = 0;
  // Two or three characters before an end hold one or two bytes.
  void end() {
    if (count == 2) out[length++] = bits >> 4;
    if (count == 3) {
      out[length++] = bits >> 10;
      out[length++] = bits >> 2 & 0xff;
    }
    count = 0;
    bits = 0;
  }

  for (final byte in text) {
    // Several encoded parts can follow each other, each with its own end.
    if (byte == 0x3d) {
      end();
      continue;
    }
    final value = byte < 128 ? _base64Values[byte] : -1;
    if (value < 0) continue;
    bits = bits << 6 | value;
    if (++count == 4) {
      out[length++] = bits >> 16;
      out[length++] = bits >> 8 & 0xff;
      out[length++] = bits & 0xff;
      bits = 0;
      count = 0;
    }
  }
  end();
  return Uint8List.sublistView(out, 0, length);
}

final List<int> _base64Values = () {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  final values = List.filled(128, -1);
  for (var i = 0; i < alphabet.length; i++) {
    values[alphabet.codeUnitAt(i)] = i;
  }
  return values;
}();

/// Reads "quoted-printable" (RFC 2045). [inHeader] is its form in headers, where
/// an underscore is a space.
Uint8List decodeQuotedPrintable(List<int> text, {bool inHeader = false}) {
  final out = BytesBuilder();
  // Spaces before the end of a line were added on the way.
  final spaces = <int>[];
  for (var i = 0; i < text.length; i++) {
    final byte = text[i];
    if (byte == 0x20 || byte == 0x09) {
      spaces.add(byte);
      continue;
    }
    if (byte == 0x0d || byte == 0x0a) spaces.clear();
    if (spaces.isNotEmpty) {
      out.add(spaces);
      spaces.clear();
    }
    if (inHeader && byte == 0x5f) {
      out.addByte(0x20);
    } else if (byte != 0x3d) {
      out.addByte(byte);
    } else {
      var end = i + 1;
      while (end < text.length && (text[end] == 0x20 || text[end] == 0x09)) {
        end++;
      }
      if (end >= text.length) {
        i = end;
      } else if (text[end] == 0x0a) {
        i = end;
      } else if (text[end] == 0x0d) {
        i = end + 1 < text.length && text[end + 1] == 0x0a ? end + 1 : end;
      } else {
        final high = _hex(i + 1 < text.length ? text[i + 1] : 0);
        final low = _hex(i + 2 < text.length ? text[i + 2] : 0);
        if (high < 0 || low < 0) {
          out.addByte(byte);
        } else {
          out.addByte(high << 4 | low);
          i += 2;
        }
      }
    }
  }
  if (inHeader) out.add(spaces);
  return out.takeBytes();
}

int _hex(int byte) => switch (byte) {
  >= 0x30 && <= 0x39 => byte - 0x30,
  >= 0x41 && <= 0x46 => byte - 0x37,
  >= 0x61 && <= 0x66 => byte - 0x57,
  _ => -1,
};

/// [bytes] in lines of 76 characters.
Uint8List encodeBase64Lines(List<int> bytes) {
  const line = 57;
  final out = BytesBuilder(copy: false);
  for (var at = 0; at < bytes.length; at += line) {
    final end = at + line < bytes.length ? at + line : bytes.length;
    out.add(ascii.encode('${base64.encode(bytes.sublist(at, end))}\r\n'));
  }
  return out.takeBytes();
}

/// [text], whose lines end with CR LF, in lines of at most 76 characters that
/// every server passes on unchanged.
String encodeQuotedPrintable(String text) {
  final out = StringBuffer();
  for (final (index, line) in text.split('\r\n').indexed) {
    if (index > 0) out.write('\r\n');
    var width = 0;
    final bytes = utf8.encode(line);
    for (var i = 0; i < bytes.length; i++) {
      final byte = bytes[i];
      final isLast = i == bytes.length - 1;
      final isPlain =
          byte > 0x20 && byte < 0x7f && byte != 0x3d ||
          (byte == 0x20 || byte == 0x09) && !isLast;
      final piece = isPlain
          ? String.fromCharCode(byte)
          : '=${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}';
      if (width + piece.length > (isLast ? 76 : 75)) {
        out.write('=\r\n');
        width = 0;
      }
      out.write(piece);
      width += piece.length;
    }
  }
  return out.toString();
}
