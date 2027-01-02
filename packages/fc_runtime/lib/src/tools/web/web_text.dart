import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_mail/fc_mail.dart' show decodeNamed;

import '../files/charset_guess.dart';
import '../files/content_type.dart';

/// The text in [bytes], which a server sent as [type], or null when they are
/// something else.
///
/// As in a browser, the mark at the beginning counts more than the [charset] of
/// the header, and that more than what a page says about itself. Only text that
/// says nothing is guessed.
String? webText(Uint8List bytes, {required String type, String? charset}) {
  final marked = switch (bytes) {
    [0xff, 0xfe, ...] => 'utf-16le',
    [0xfe, 0xff, ...] => 'utf-16be',
    [0xef, 0xbb, 0xbf, ...] => 'utf-8',
    _ => null,
  };
  final named = marked ?? charset;
  if (named != null && named.startsWith('utf-16')) {
    // The zero bytes of this encoding say nothing, a zero character does.
    final text = decodeNamed(bytes, named == 'utf-16' ? 'utf-16le' : named);
    if (text != null) return text.contains('\u0000') ? null : text;
  }
  if (looksBinary(bytes)) return null;
  // JSON is UTF-8 by its standard, and many servers name another set for it.
  if (type.contains('json') && isMostlyUtf8(bytes)) return _utf8(bytes);
  return decodeNamed(bytes, named) ??
      _asDeclared(bytes, type) ??
      (_isUtf8(bytes)
          ? _utf8(bytes)
          : decodeNamed(bytes, guessCharset(bytes) ?? westernCharset));
}

String _utf8(Uint8List bytes) => utf8.decode(bytes, allowMalformed: true);

/// Also when there is nothing but ASCII.
bool _isUtf8(Uint8List bytes) =>
    isMostlyUtf8(bytes) || bytes.every((byte) => byte < 0x80);

/// Declarations stand at the beginning, but some pages have long comments or
/// scripts before them.
const int _maxHead = 4096;

final RegExp _comments = RegExp('<!--.*?-->', dotAll: true);

final RegExp _declarations = RegExp(
  r'''<\?xml\s[^>]{0,200}?encoding\s*=\s*["']([A-Za-z0-9_.:-]+)'''
  r'''|<meta\s[^>]{0,300}?charset\s*=\s*["']?\s*([A-Za-z0-9_.:-]+)''',
  caseSensitive: false,
);

/// The text in the encoding that a page or an XML file names itself.
String? _asDeclared(Uint8List bytes, String type) {
  if (type.isNotEmpty && !type.contains('html') && !type.contains('xml')) {
    return null;
  }
  final head = latin1
      .decode(
        bytes.length > _maxHead
            ? Uint8List.sublistView(bytes, 0, _maxHead)
            : bytes,
      )
      .replaceAll(_comments, '');
  for (final match in _declarations.allMatches(head)) {
    final name = (match[1] ?? match[2])!.toLowerCase();
    // It could not have been read if it were that.
    final text = name.startsWith('utf-16')
        ? _utf8(bytes)
        : decodeNamed(bytes, name);
    if (text != null) return text;
  }
  return null;
}
