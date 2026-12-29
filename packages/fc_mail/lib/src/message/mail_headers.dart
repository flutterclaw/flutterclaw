import 'dart:convert';
import 'dart:typed_data';

import 'charsets.dart';
import 'encoded_words.dart';
import 'mail_address.dart';
import 'mail_date.dart';

/// The lines above a message or one of its parts.
final class MailHeaders {
  const MailHeaders(this._fields);

  static const MailHeaders none = MailHeaders([]);

  static const int _maxFields = 1000;

  /// Names in lower case with what stands behind them on one line.
  final List<(String, String)> _fields;

  /// Reads the lines of [bytes], which end before the empty line.
  static MailHeaders parse(Uint8List bytes) {
    final fields = <(String, String)>[];
    // Some programs write other letters than ASCII without saying how.
    for (final line in decodeUnnamed(bytes).split('\n')) {
      final text = line.endsWith('\r')
          ? line.substring(0, line.length - 1)
          : line;
      if (text.startsWith(' ') || text.startsWith('\t')) {
        if (fields.isEmpty) continue;
        final (name, value) = fields.last;
        fields.last = (name, '$value ${text.trimLeft()}');
        continue;
      }
      final colon = text.indexOf(':');
      if (colon <= 0 || fields.length >= _maxFields) continue;
      fields.add((
        text.substring(0, colon).trim().toLowerCase(),
        text.substring(colon + 1).trim(),
      ));
    }
    return MailHeaders(fields);
  }

  /// The first line called [name], as it was sent.
  String? operator [](String name) =>
      _fields.where((field) => field.$1 == name.toLowerCase()).firstOrNull?.$2;

  /// The line called [name] for people.
  String text(String name) => decodeWords(this[name] ?? '').trim();

  List<MailAddress> addresses(String name) => [
    for (final (key, value) in _fields)
      if (key == name.toLowerCase()) ...parseAddresses(value),
  ];

  /// The ids of messages in [name], such as `<abc@example.com>`.
  List<String> ids(String name) => [
    for (final match in _id.allMatches(this[name] ?? '')) match[0]!,
  ];

  // Only what may stand in an id, because answers repeat it in their headers.
  static final RegExp _id = RegExp(r'<[!-;=?-~]{1,990}>');

  String get subject => text('subject');

  /// When the sender says it was sent, in UTC.
  DateTime? get date => parseMailDate(this['date'] ?? '');

  String? get messageId => ids('message-id').firstOrNull;
}

/// A header with parameters, such as `text/plain; charset=utf-8`.
final class HeaderValue {
  const HeaderValue(this.value, this.parameters);

  /// In lower case.
  final String value;

  /// Names in lower case. What was written in pieces or in another character
  /// set (RFC 2231) is one readable text.
  final Map<String, String> parameters;

  static final RegExp _parameter = RegExp(
    r';\s*([^\s=;]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"?|([^;]*))',
  );

  static HeaderValue parse(String? header) {
    final text = header ?? '';
    final end = text.indexOf(';');
    final plain = <String, String>{};
    final pieces = <String, Map<int, (String, bool)>>{};
    final rest = end < 0 ? '' : text.substring(end);
    for (final match in _parameter.allMatches(rest)) {
      final raw = match[1]!.toLowerCase();
      final value =
          match[2]?.replaceAllMapped(
            RegExp(r'\\(.)'),
            (escaped) => escaped[1]!,
          ) ??
          match[3]!.trim();
      final name = RegExp(r'^([^*]+)(?:\*(\d{1,3}))?(\*)?$').firstMatch(raw);
      if (name == null || name[2] == null && name[3] == null) {
        plain.putIfAbsent(raw, () => decodeWords(value));
        continue;
      }
      (pieces[name[1]!] ??= {})[int.parse(name[2] ?? '0')] = (
        value,
        name[3] != null,
      );
    }
    return HeaderValue(
      (end < 0 ? text : text.substring(0, end)).trim().toLowerCase(),
      {
        ...plain,
        // The better form, which stands beside the old one for old programs.
        for (final MapEntry(:key, :value) in pieces.entries) key: _join(value),
      },
    );
  }

  static String _join(Map<int, (String, bool)> pieces) {
    String? charset;
    final bytes = BytesBuilder();
    for (var i = 0; pieces[i] != null; i++) {
      var (text, isEncoded) = pieces[i]!;
      if (i == 0 && isEncoded) {
        final parts = text.split("'");
        if (parts.length >= 3) {
          charset = parts.first;
          text = parts.skip(2).join("'");
        }
      }
      bytes.add(isEncoded ? _fromPercent(text) : utf8.encode(text));
    }
    return decodeCharset(bytes.takeBytes(), charset);
  }

  static List<int> _fromPercent(String text) {
    final out = <int>[];
    for (var i = 0; i < text.length; i++) {
      final code = text[i] == '%' && i + 2 < text.length
          ? int.tryParse(text.substring(i + 1, i + 3), radix: 16)
          : null;
      if (code == null) {
        out.addAll(utf8.encode(text[i]));
      } else {
        out.add(code);
        i += 2;
      }
    }
    return out;
  }
}
