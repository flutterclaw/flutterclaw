/// The cryptography under the protocol. All of it is synchronous but [pbkdf2]:
/// taking a counter or a key and using it must not be separated by a wait.
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as c;
import 'package:cryptography/dart.dart' as c;

import 'aes_modes.dart';

export 'aes_modes.dart' show AesCbcDecrypter, AesCbcEncrypter, aesCtr;
export 'curve.dart';

final Random _random = Random.secure();

/// Something that was encrypted or signed is not what it should be, or a key has
/// the wrong form. The text never tells about the content.
final class CryptoFailure implements Exception {
  const CryptoFailure(this.what);

  final String what;

  @override
  String toString() => 'CryptoFailure: $what';
}

Uint8List randomBytes(int length) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = _random.nextInt(256);
  }
  return bytes;
}

Uint8List sha256Of(List<int> bytes) => _bytesOf(sha256.convert(bytes));

Uint8List hmacSha256(List<int> key, List<int> bytes) =>
    _bytesOf(Hmac(sha256, key).convert(bytes));

/// HKDF with SHA-256 (RFC 5869). Without a [salt] it is 32 zeros.
Uint8List hkdf(
  List<int> secret, {
  required int length,
  List<int>? salt,
  String info = '',
}) =>
    hkdfWithBytes(secret, length: length, salt: salt, info: utf8.encode(info));

/// [hkdf] with an [info] that is no text.
Uint8List hkdfWithBytes(
  List<int> secret, {
  required int length,
  required List<int> info,
  List<int>? salt,
}) {
  if (length > 255 * 32) throw ArgumentError.value(length, 'length');
  final key = hmacSha256(
    salt == null || salt.isEmpty ? Uint8List(32) : salt,
    secret,
  );
  final hmac = Hmac(sha256, key);
  final output = Uint8List(length);
  var block = const <int>[];
  for (var at = 0, count = 1; at < length; at += 32, count++) {
    block = hmac.convert([...block, ...info, count]).bytes;
    output.setRange(at, min(at + 32, length), block);
  }
  return output;
}

/// AES-CBC with the padding of PKCS #7. [key] has 16 or 32 bytes.
Uint8List aesCbcEncrypt(List<int> bytes, List<int> key, List<int> iv) {
  final cipher = AesCbcEncrypter(key, iv);
  return _joined(cipher.add(bytes), cipher.finish());
}

/// The way back. Throws a [CryptoFailure] when the length or the padding is
/// wrong, which says nothing about who wrote it: check a MAC first.
Uint8List aesCbcDecrypt(List<int> bytes, List<int> key, List<int> iv) {
  final cipher = AesCbcDecrypter(key, iv);
  return _joined(cipher.add(bytes), cipher.finish());
}

/// AES-256-GCM. The tag of 16 bytes stands behind the encrypted bytes, and
/// [nonce] has 12.
Uint8List aesGcmEncrypt(
  List<int> bytes,
  List<int> key,
  List<int> nonce, {
  List<int> aad = const [],
}) {
  _checkGcm(key, nonce);
  final box = _gcm.encryptSync(
    bytes,
    secretKeyData: c.SecretKeyData(key),
    nonce: nonce,
    aad: aad,
  );
  return _joined(box.cipherText, box.mac.bytes);
}

/// The way back. Throws a [CryptoFailure] when anything was changed.
Uint8List aesGcmDecrypt(
  List<int> bytes,
  List<int> key,
  List<int> nonce, {
  List<int> aad = const [],
}) {
  _checkGcm(key, nonce);
  if (bytes.length < 16) throw const CryptoFailure('too short');
  final end = bytes.length - 16;
  try {
    return Uint8List.fromList(
      _gcm.decryptSync(
        c.SecretBox(
          bytes.sublist(0, end),
          nonce: nonce,
          mac: c.Mac(bytes.sublist(end)),
        ),
        secretKeyData: c.SecretKeyData(key),
        aad: aad,
      ),
    );
  } on c.SecretBoxAuthenticationError {
    throw const CryptoFailure('tag');
  }
}

final c.DartAesGcm _gcm = c.DartAesGcm.with256bits();

void _checkGcm(List<int> key, List<int> nonce) {
  if (key.length != 32) throw const CryptoFailure('key length');
  if (nonce.length != 12) throw const CryptoFailure('nonce length');
}

/// PBKDF2 with HMAC-SHA-256. It takes up to some seconds on a phone, so it runs
/// in an isolate of its own.
Future<Uint8List> pbkdf2(
  List<int> password,
  List<int> salt, {
  required int iterations,
  required int length,
}) => Isolate.run(() async {
  final key = await c.DartPbkdf2(
    macAlgorithm: c.Hmac.sha256(),
    iterations: iterations,
    bits: length * 8,
    pausePeriod: Duration.zero,
  ).deriveKey(secretKey: c.SecretKeyData(password), nonce: salt);
  return Uint8List.fromList(await key.extractBytes());
});

/// Compares without telling by the time where the first difference is.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

Uint8List _bytesOf(Digest digest) => Uint8List.fromList(digest.bytes);

Uint8List _joined(List<int> a, List<int> b) => Uint8List(a.length + b.length)
  ..setRange(0, a.length, a)
  ..setRange(a.length, a.length + b.length, b);
