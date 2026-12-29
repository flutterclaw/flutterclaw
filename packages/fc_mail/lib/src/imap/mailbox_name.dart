import 'dart:convert';

import '../mail_failure.dart';

/// The name of a folder the way IMAP writes it: "modified UTF-7" (RFC 3501,
/// 5.1.3).
String encodeMailboxName(String name) {
  final out = StringBuffer();
  final wide = <int>[];
  void flush() {
    if (wide.isEmpty) return;
    final bytes = [
      for (final unit in wide) ...[unit >> 8, unit & 0xff],
    ];
    out.write(
      '&${base64.encode(bytes).replaceAll('=', '').replaceAll('/', ',')}-',
    );
    wide.clear();
  }

  for (final unit in name.codeUnits) {
    if (unit < 0x20 || unit == 0x7f) {
      // A line break would begin another command.
      throw MailFailure(MailProblem.notFound);
    }
    if (unit > 0x7e) {
      wide.add(unit);
      continue;
    }
    flush();
    out.write(unit == 0x26 ? '&-' : String.fromCharCode(unit));
  }
  flush();
  return out.toString();
}

/// Reads what [encodeMailboxName] writes. What is not written that way stays as
/// it is: some servers send UTF-8.
String decodeMailboxName(String name) =>
    name.replaceAllMapped(RegExp('&([A-Za-z0-9+,]*)-'), (match) {
      final code = match[1]!;
      if (code.isEmpty) return '&';
      final padded = code
          .replaceAll(',', '/')
          .padRight((code.length + 3) ~/ 4 * 4, '=');
      try {
        final bytes = base64.decode(padded);
        return String.fromCharCodes([
          for (var i = 0; i + 1 < bytes.length; i += 2)
            bytes[i] << 8 | bytes[i + 1],
        ]);
      } on FormatException {
        return match[0]!;
      }
    });
