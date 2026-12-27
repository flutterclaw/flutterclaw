import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

/// The claims of a JSON Web Token, without checking who signed it. Null if
/// [token] is not one.
JsonMap? jwtClaims(String token) => _part(token, 1);

JsonMap? _part(String token, int index) {
  final parts = token.split('.');
  if (parts.length != 3) return null;
  try {
    return tryDecodeJsonObject(
      utf8.decode(base64UrlDecodeLenient(parts[index])),
    );
  } on FormatException {
    return null;
  }
}

List<int>? _bytes(String? text) {
  if (text == null) return null;
  try {
    return base64UrlDecodeLenient(text);
  } on FormatException {
    return null;
  }
}

/// Whether one of [keys], the `keys` of a JWKS document, signed [token] with
/// RS256.
bool hasValidRs256Signature(String token, List<JsonMap> keys) {
  final header = _part(token, 0);
  if (header == null || header.str('alg') != 'RS256') return false;
  final kid = header.str('kid');
  final dot = token.lastIndexOf('.');
  final signed = ascii.encode(token.substring(0, dot));
  final signature = _bytes(token.substring(dot + 1));
  if (signature == null) return false;
  for (final key in keys) {
    if (key.str('kty') != 'RSA' || kid != null && key.str('kid') != kid) {
      continue;
    }
    final n = _bytes(key.str('n'));
    final e = _bytes(key.str('e'));
    if (n == null || e == null) continue;
    if (_verify(signed, signature, n, e)) return true;
  }
  return false;
}

/// ASN.1 prefix of a SHA-256 digest, from RFC 8017 section 9.2.
const List<int> _sha256Prefix = [
  0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, //
  0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
];

/// RSASSA-PKCS1-v1_5 with SHA-256.
bool _verify(
  List<int> message,
  List<int> signature,
  List<int> modulus,
  List<int> exponent,
) {
  final n = _toInt(modulus);
  final s = _toInt(signature);
  final length = (n.bitLength + 7) ~/ 8;
  if (signature.length != length || length < 256 || s >= n) return false;
  final digest = [..._sha256Prefix, ...sha256.convert(message).bytes];
  final expected = Uint8List(length)
    ..fillRange(0, length, 0xff)
    ..[0] = 0
    ..[1] = 1
    ..[length - digest.length - 1] = 0
    ..setAll(length - digest.length, digest);
  // Comparing whole blocks, rather than parsing the padding, leaves no room
  // for forged ones.
  return s.modPow(_toInt(exponent), n) == _toInt(expected);
}

BigInt _toInt(List<int> bytes) =>
    bytes.isEmpty ? BigInt.zero : BigInt.parse(hexEncode(bytes), radix: 16);
