import 'dart:convert';
import 'dart:typed_data';

import 'encoded_words.dart';
import 'mail_address.dart';
import 'mail_date.dart';
import 'transfer_encoding.dart';

/// A file to send along.
typedef DraftFile = ({String name, String mimeType, Uint8List bytes});

/// A message that is going to be sent.
final class MailDraft {
  const MailDraft({
    required this.from,
    required this.to,
    required this.subject,
    required this.text,
    required this.date,
    required this.messageId,
    this.html,
    this.cc = const [],
    this.bcc = const [],
    this.files = const [],
    this.inReplyTo,
    this.references = const [],
  });

  final MailAddress from;
  final List<MailAddress> to;
  final List<MailAddress> cc;

  /// They get it, and it does not name them to anybody.
  final List<MailAddress> bcc;
  final String subject;
  final String text;

  /// The same with formatting, for programs that show it instead of [text].
  final String? html;
  final DateTime date;

  /// With its angle brackets.
  final String messageId;
  final List<DraftFile> files;
  final String? inReplyTo;
  final List<String> references;

  /// The addresses it goes to, each once.
  List<String> get recipients => {
    for (final one in [...to, ...cc, ...bcc]) one.key: one.address,
  }.values.toList();

  /// The message as it goes over the wire: ASCII, in short lines.
  Uint8List build() {
    final out = BytesBuilder(copy: false);
    void line(String text) => out.add(ascii.encode('$text\r\n'));

    line(_folded('From', [_shown(from)]));
    if (to.isNotEmpty) line(_folded('To', to.map(_shown).toList()));
    if (cc.isNotEmpty) line(_folded('Cc', cc.map(_shown).toList()));
    if (to.isEmpty && cc.isEmpty) line('To: undisclosed-recipients:;');
    line(_folded('Subject', encodeWords(_flat(subject)), separator: ' '));
    line('Date: ${formatMailDate(date)}');
    line('Message-ID: $messageId');
    if (inReplyTo case final id?) line('In-Reply-To: $id');
    if (references.isNotEmpty) {
      line(_folded('References', references, separator: ' '));
    }
    line('MIME-Version: 1.0');
    if (files.isEmpty) {
      _body(line);
      return out.takeBytes();
    }
    final boundary = _boundary;
    line('Content-Type: multipart/mixed; boundary="$boundary"');
    line('');
    line('--$boundary');
    _body(line);
    for (final file in files) {
      line('--$boundary');
      line('Content-Type: ${_type(file.mimeType)}');
      line('Content-Transfer-Encoding: base64');
      line('Content-Disposition: attachment;${_fileName(file.name)}');
      line('');
      out.add(encodeBase64Lines(file.bytes));
    }
    line('--$boundary--');
    return out.takeBytes();
  }

  /// Made of the id, which is in no other message, and never in base64.
  String get _boundary =>
      '=_${messageId.replaceAll(RegExp('[^A-Za-z0-9]'), '').substringTo(40)}';

  /// The best one comes last (RFC 2046, 5.1.4).
  void _body(void Function(String) line) {
    final html = this.html;
    if (html == null) return _text(line, 'plain', text);
    // Not the other one with something behind it, which some programs take for
    // the same.
    final boundary = '=.text$_boundary';
    line('Content-Type: multipart/alternative; boundary="$boundary"');
    line('');
    line('--$boundary');
    _text(line, 'plain', text);
    line('--$boundary');
    _text(line, 'html', html);
    line('--$boundary--');
  }

  static void _text(void Function(String) line, String kind, String text) {
    final body = text.replaceAll(RegExp('\r\n|\r|\n'), '\r\n');
    final isPlain =
        body.codeUnits.every(
          (unit) =>
              unit < 0x7f && unit >= 0x20 || const {9, 10, 13}.contains(unit),
        ) &&
        body.split('\r\n').every((line) => line.length <= 900);
    line('Content-Type: text/$kind; charset=utf-8');
    line('Content-Transfer-Encoding: ${isPlain ? '7bit' : 'quoted-printable'}');
    line('');
    line(isPlain ? body : encodeQuotedPrintable(body));
  }

  static String _shown(MailAddress address) {
    final name = _flat(address.name);
    if (name.isEmpty) return address.address;
    final isWord = RegExp(r"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~ -]+$").hasMatch(name);
    final isAscii = name.codeUnits.every((unit) => unit >= 32 && unit < 127);
    final written = isWord
        ? name
        : isAscii && !name.contains('=?') && name.length < 200
        ? '"${name.replaceAllMapped(RegExp(r'["\\]'), (match) => '\\${match[0]}')}"'
        : encodeWords(name).join('\r\n ');
    return '$written <${address.address}>';
  }

  /// A line break in a header would begin another header.
  static String _flat(String text) =>
      text.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();

  /// Breaks a header before it gets longer than mail servers like.
  static String _folded(
    String name,
    List<String> values, {
    String separator = ', ',
  }) {
    final out = StringBuffer('$name:');
    var width = name.length + 1;
    for (final (index, value) in values.indexed) {
      final piece = index + 1 < values.length
          ? '$value${separator.trimRight()}'
          : value;
      if (index > 0 && width + piece.length > 75) {
        out.write('\r\n');
        width = 0;
      }
      out.write(' $piece');
      width += piece.length + 1;
    }
    return '$out';
  }

  static String _type(String mimeType) =>
      RegExp(r'^[a-z0-9.+-]+/[a-z0-9.+-]+$').hasMatch(mimeType)
      ? mimeType
      : 'application/octet-stream';

  /// The name for new programs, and one in ASCII for old ones.
  static String _fileName(String name) {
    final flat = _flat(name).substringTo(200);
    final plain = flat
        .replaceAll(RegExp(r'[^\x20-\x7e]'), '_')
        .replaceAll(RegExp(r'["\\]'), '_');
    final quoted = '\r\n filename="$plain"';
    if (plain == flat) return quoted;
    final out = StringBuffer();
    var piece = StringBuffer();
    var index = 0;
    void flush() {
      out.write(
        ';\r\n filename*${index++}*=${index == 1 ? "UTF-8''" : ''}$piece',
      );
      piece = StringBuffer();
    }

    for (final byte in utf8.encode(flat)) {
      final isPlain = RegExp('[A-Za-z0-9._-]')
          .hasMatch(String.fromCharCode(byte));
      piece.write(
        isPlain
            ? String.fromCharCode(byte)
            : '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}',
      );
      if (piece.length > 50) flush();
    }
    if (piece.isNotEmpty) flush();
    return '$quoted$out';
  }
}

extension on String {
  String substringTo(int length) =>
      this.length <= length ? this : substring(0, length);
}
