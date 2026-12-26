import 'dart:convert';
import 'dart:math';

final Random _random = Random.secure();

/// Random bytes from the platform's cryptographic generator.
List<int> randomBytes(int length) =>
    List<int>.generate(length, (_) => _random.nextInt(256), growable: false);

/// [bytes] random bytes in lowercase hexadecimal.
String randomHex(int bytes) => hexEncode(randomBytes(bytes));

/// [bytes] random bytes in unpadded base64url, suitable for tokens.
String randomToken([int bytes = 32]) => base64UrlNoPad(randomBytes(bytes));

/// A random (version 4) UUID.
String newUuid() {
  final b = randomBytes(16);
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = hexEncode(b);
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// A UUID without dashes, the form Hermes uses for epochs and row ids.
String newUuidHex() => newUuid().replaceAll('-', '');

String hexEncode(List<int> bytes) {
  const digits = '0123456789abcdef';
  final out = StringBuffer();
  for (final byte in bytes) {
    out
      ..write(digits[(byte >> 4) & 0xf])
      ..write(digits[byte & 0xf]);
  }
  return out.toString();
}

/// Decodes hexadecimal text; throws [FormatException] if it is malformed.
List<int> hexDecode(String text) {
  if (text.length.isOdd) throw FormatException('Odd-length hex', text);
  return [
    for (var i = 0; i < text.length; i += 2)
      int.parse(text.substring(i, i + 2), radix: 16),
  ];
}

String base64UrlNoPad(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// Decodes base64url with or without padding.
List<int> base64UrlDecodeLenient(String text) {
  final clean = text
      .replaceAll('=', '')
      .replaceAll('+', '-')
      .replaceAll('/', '_');
  return base64Url.decode(clean.padRight((clean.length + 3) ~/ 4 * 4, '='));
}

/// Compares two secrets without leaking, through timing, where they differ.
bool constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length; i++) {
    diff |= x[i] ^ (y.isEmpty ? 0 : y[i % y.length]);
  }
  return diff == 0;
}
