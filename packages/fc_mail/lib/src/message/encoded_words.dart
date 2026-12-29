import 'dart:convert';
import 'dart:typed_data';

import 'charsets.dart';
import 'transfer_encoding.dart';

final RegExp _word = RegExp(r'=\?([^?\s]{1,60})\?([bBqQ])\?([^?\r\n]*)\?=');

/// Reads the words of a header that are written in ASCII although they are not
/// (RFC 2047). Everything else stays as it is.
String decodeWords(String header) {
  if (!header.contains('=?')) return header;
  final out = StringBuffer();
  var at = 0;
  // Neighbors in the same character set are joined before they are decoded:
  // some programs cut in the middle of a character.
  String? charset;
  final bytes = BytesBuilder();
  void flush() {
    if (charset != null) out.write(decodeCharset(bytes.takeBytes(), charset));
    charset = null;
  }

  for (final match in _word.allMatches(header)) {
    final between = header.substring(at, match.start);
    if (charset == null || between.trim().isNotEmpty) {
      flush();
      out.write(between);
    }
    // A language can follow the character set (RFC 2231).
    final next = match[1]!.split('*').first.toLowerCase();
    if (charset != null && charset != next) flush();
    charset = next;
    final text = ascii.encode(_asciiOnly(match[3]!));
    bytes.add(
      match[2]!.toLowerCase() == 'b'
          ? decodeBase64(text)
          : decodeQuotedPrintable(text, inHeader: true),
    );
    at = match.end;
  }
  flush();
  out.write(header.substring(at));
  return out.toString();
}

String _asciiOnly(String text) => text.replaceAll(RegExp(r'[^\x00-\x7f]'), '');

/// [text] for a header: as it is when it is plain ASCII, otherwise in words of
/// at most 75 characters.
List<String> encodeWords(String text) {
  final isPlain =
      text.codeUnits.every((unit) => unit >= 0x20 && unit < 0x7f) &&
      !text.contains('=?');
  if (isPlain) return text.split(' ');
  final words = <String>[];
  final piece = BytesBuilder();
  void flush() {
    if (piece.isEmpty) return;
    words.add('=?UTF-8?B?${base64.encode(piece.takeBytes())}?=');
  }

  for (final rune in text.runes) {
    final bytes = utf8.encode(String.fromCharCode(rune));
    if (piece.length + bytes.length > 45) flush();
    piece.add(bytes);
  }
  flush();
  return words;
}
