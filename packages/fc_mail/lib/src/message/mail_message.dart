import 'dart:typed_data';

import 'charsets.dart';
import 'mail_headers.dart';
import 'transfer_encoding.dart';

/// A piece of the text of a message.
typedef MailText = ({String text, bool isHtml});

/// A file that came with a message.
final class MailAttachment {
  const MailAttachment({
    required this.name,
    required this.mimeType,
    required this.bytes,
    this.isInline = false,
  });

  /// As the sender wrote it: not a safe name for a file. Empty when there is
  /// none.
  final String name;
  final String mimeType;
  final Uint8List bytes;

  /// It belongs into the text, like the picture of a signature.
  final bool isInline;
}

/// A message, taken apart.
final class MailMessage {
  const MailMessage({
    required this.headers,
    required this.texts,
    required this.attachments,
    this.isEncrypted = false,
  });

  final MailHeaders headers;

  /// In order. Of the same text in several forms there is one.
  final List<MailText> texts;
  final List<MailAttachment> attachments;

  /// Only the owner of a key can read it.
  final bool isEncrypted;

  static const int _maxDepth = 20;
  static const int _maxParts = 500;

  /// Takes [source] apart. Whatever is broken or cut off in it, what can be read
  /// is there: this never fails.
  static MailMessage parse(Uint8List source) {
    final reader = _PartReader();
    final headers = reader.read(source, depth: 0);
    return MailMessage(
      headers: headers,
      texts: reader.texts,
      attachments: reader.attachments,
      isEncrypted: reader.isEncrypted,
    );
  }
}

/// Where the headers end and what follows begins.
(Uint8List, Uint8List) splitHeaders(Uint8List source) {
  for (var at = 0; at < source.length;) {
    final end = source.indexOf(10, at);
    final next = end < 0 ? source.length : end + 1;
    final length = (end < 0 ? next : end) - at;
    if (length == 0 || length == 1 && source[at] == 13) {
      return (
        Uint8List.sublistView(source, 0, at),
        Uint8List.sublistView(source, next),
      );
    }
    at = next;
  }
  return (source, Uint8List(0));
}

final class _PartReader {
  final List<MailText> texts = [];
  final List<MailAttachment> attachments = [];
  bool isEncrypted = false;
  int _parts = 0;

  MailHeaders read(Uint8List source, {required int depth, String? usual}) {
    final (head, body) = splitHeaders(source);
    final headers = MailHeaders.parse(head);
    _parts++;
    final given = HeaderValue.parse(headers['content-type']);
    final type = HeaderValue(
      given.value.contains('/') ? given.value : usual ?? 'text/plain',
      given.parameters,
    );
    _take(headers, type, body, depth);
    return headers;
  }

  void _take(MailHeaders headers, HeaderValue type, Uint8List body, int depth) {
    final boundary = type.parameters['boundary'] ?? '';
    if (type.value.startsWith('multipart/') && boundary.isNotEmpty) {
      if (depth >= MailMessage._maxDepth) return;
      _multipart(type, boundary, body, depth);
      return;
    }
    if (type.value.contains('pkcs7-mime') &&
        type.parameters['smime-type'] != 'signed-data') {
      isEncrypted = true;
    }
    final disposition = HeaderValue.parse(headers['content-disposition']);
    final name =
        disposition.parameters['filename'] ?? type.parameters['name'] ?? '';
    final isText =
        const {'text/plain', 'text/html'}.contains(type.value) &&
        disposition.value != 'attachment' &&
        name.isEmpty;
    final bytes = _decoded(headers['content-transfer-encoding'], body);
    if (!isText) {
      attachments.add(
        MailAttachment(
          name: name.isEmpty ? _nameOf(type, bytes) : name,
          mimeType: type.value,
          bytes: bytes,
          isInline:
              disposition.value != 'attachment' &&
              headers['content-id'] != null,
        ),
      );
      return;
    }
    final isHtml = type.value == 'text/html';
    var text = decodeCharset(
      bytes,
      type.parameters['charset'] ?? (isHtml ? _charsetInside(bytes) : null),
    ).replaceAll('\r\n', '\n');
    if (type.parameters['format']?.toLowerCase() == 'flowed') {
      text = _unwrapped(
        text,
        dropsSpace: type.parameters['delsp']?.toLowerCase() == 'yes',
      );
    }
    texts.add((text: text, isHtml: isHtml));
  }

  void _multipart(
    HeaderValue type,
    String boundary,
    Uint8List body,
    int depth,
  ) {
    if (type.value == 'multipart/encrypted') isEncrypted = true;
    final usual = type.value == 'multipart/digest' ? 'message/rfc822' : null;
    final parts = partsBetween(body, boundary);
    if (type.value != 'multipart/alternative') {
      for (final part in parts) {
        if (_parts >= MailMessage._maxParts) return;
        read(part, depth: depth + 1, usual: usual);
      }
      return;
    }
    // The same text in several forms: the plain one if it says anything.
    final before = [...texts];
    texts.clear();
    final forms = <List<MailText>>[];
    for (final part in parts) {
      if (_parts >= MailMessage._maxParts) break;
      read(part, depth: depth + 1);
      if (texts.any((text) => text.text.trim().isNotEmpty)) {
        forms.add([...texts]);
      }
      texts.clear();
    }
    final best =
        forms.where((form) => form.every((text) => !text.isHtml)).firstOrNull ??
        forms.lastOrNull;
    texts
      ..addAll(before)
      ..addAll(best ?? const []);
  }

  static Uint8List _decoded(String? encoding, Uint8List body) =>
      switch (encoding?.trim().toLowerCase()) {
        'base64' => decodeBase64(body),
        'quoted-printable' => decodeQuotedPrintable(body),
        _ => body,
      };

  /// A message inside a message is called after its subject.
  static String _nameOf(HeaderValue type, Uint8List bytes) {
    if (type.value != 'message/rfc822') return '';
    final subject = MailHeaders.parse(splitHeaders(bytes).$1).subject;
    return '${subject.isEmpty ? 'message' : subject}.eml';
  }

  /// The character set a page names in its own head.
  static String? _charsetInside(Uint8List bytes) {
    final head = String.fromCharCodes(
      bytes.length > 2048 ? Uint8List.sublistView(bytes, 0, 2048) : bytes,
    );
    return RegExp(
      r'''<meta[^>]{0,200}charset\s*=\s*["']?([A-Za-z0-9_:-]+)''',
      caseSensitive: false,
    ).firstMatch(head)?[1];
  }

  /// Puts lines together that a program broke for old screens (RFC 3676).
  static String _unwrapped(String text, {required bool dropsSpace}) {
    final out = StringBuffer();
    final lines = text.split('\n');
    for (final (index, line) in lines.indexed) {
      final body = line.startsWith(' ') ? line.substring(1) : line;
      final goesOn = _goesOn(lines, index);
      final isJoined = index > 0 && _goesOn(lines, index - 1);
      final own = isJoined ? body.replaceFirst(RegExp('^>+ ?'), '') : body;
      // The space may have gone with the mark of the quote.
      final isShorter = goesOn && dropsSpace && own.endsWith(' ');
      out.write(isShorter ? own.substring(0, own.length - 1) : own);
      if (!goesOn && index + 1 < lines.length) out.write('\n');
    }
    return '$out';
  }

  static bool _goesOn(List<String> lines, int index) =>
      index + 1 < lines.length &&
      lines[index].endsWith(' ') &&
      lines[index] != '-- ' &&
      _quoteDepth(lines[index + 1]) == _quoteDepth(lines[index]);

  static int _quoteDepth(String line) =>
      RegExp('^>*').firstMatch(line)![0]!.length;
}

/// The parts of a "multipart" body. The last one may have no end.
List<Uint8List> partsBetween(Uint8List body, String boundary) {
  final mark = [0x2d, 0x2d, ...boundary.codeUnits];
  final parts = <Uint8List>[];
  int? start;
  for (var at = 0; at < body.length;) {
    final end = body.indexOf(10, at);
    final next = end < 0 ? body.length : end + 1;
    if (_startsWith(body, at, mark)) {
      final after = Uint8List.sublistView(body, at + mark.length, next);
      final isEnd = after.length >= 2 && after[0] == 0x2d && after[1] == 0x2d;
      if (isEnd || after.every((byte) => byte <= 0x20)) {
        if (start != null) parts.add(_without(body, start, at));
        start = isEnd ? null : next;
        if (isEnd) return parts;
      }
    }
    at = next;
  }
  if (start != null) parts.add(Uint8List.sublistView(body, start));
  return parts;
}

/// The line break in front of a boundary belongs to the boundary.
Uint8List _without(Uint8List body, int start, int end) {
  var last = end;
  if (last > start && body[last - 1] == 10) last--;
  if (last > start && body[last - 1] == 13) last--;
  return Uint8List.sublistView(body, start, last);
}

bool _startsWith(Uint8List body, int at, List<int> mark) {
  if (at + mark.length > body.length) return false;
  for (var i = 0; i < mark.length; i++) {
    if (body[at + i] != mark[i]) return false;
  }
  return true;
}
