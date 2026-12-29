import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'edwards.dart';
import 'field.dart';
import 'primitives.dart';

/// Signatures with keys of Curve25519, after the specification of XEdDSA.
///
/// The highest bit of a signature, which is always zero in Ed25519, holds the
/// sign of the public key, because X25519 does not write it. The clients of
/// WhatsApp do the same.

/// The number of elements that the base point makes.
final BigInt _order =
    BigInt.two.pow(252) +
    BigInt.parse('27742317777372353535851937790883648493');

/// Signs [message]. Two signatures of the same message differ.
///
/// The arithmetic with [privateKey] modulo the order uses `BigInt`, whose time
/// depends on the numbers. Whoever could measure that runs inside this process.
Uint8List xeddsaSign(List<int> privateKey, List<int> message) =>
    xeddsaSignWith(privateKey, message, randomBytes(64));

/// [xeddsaSign] with given random bytes. Apart from tests, nobody may use the
/// same ones twice.
Uint8List xeddsaSignWith(
  List<int> privateKey,
  List<int> message,
  Uint8List random,
) {
  if (privateKey.length != 32 || random.length != 64) {
    throw const CryptoFailure('key length');
  }
  final scalar = Uint8List.fromList(privateKey);
  scalar[0] &= 0xf8;
  scalar[31] = (scalar[31] & 0x7f) | 0x40;
  final publicKey = EdwardsPoint.multiplyBase(scalar).toBytes();
  final nonce = _reduced([
    0xfe,
    for (var i = 0; i < 31; i++) 0xff,
    ...scalar,
    ...message,
    ...random,
  ]);
  final commitment = EdwardsPoint.multiplyBase(_toBytes(nonce)).toBytes();
  final challenge = _reduced([...commitment, ...publicKey, ...message]);
  final answer = (nonce + challenge * _fromBytes(scalar)) % _order;
  return Uint8List(64)
    ..setRange(0, 32, commitment)
    ..setRange(32, 64, _toBytes(answer))
    ..[63] |= publicKey[31] & 0x80;
}

/// Whether [signature] of [message] was made with the private key for
/// [publicKey], which has 32 bytes. Never throws, whatever comes from outside.
bool xeddsaVerify(List<int> publicKey, List<int> message, List<int> signature) {
  if (publicKey.length != 32 || signature.length != 64) return false;
  final point = _edwards(publicKey, signature[63] & 0x80);
  if (point == null) return false;
  final answer = Uint8List.fromList(signature.sublist(32));
  answer[31] &= 0x7f;
  if (_fromBytes(answer) >= _order) return false;
  final commitment = signature.sublist(0, 32);
  final challenge = _reduced([...commitment, ...point.toBytes(), ...message]);
  final expected =
      EdwardsPoint.multiplyBase(answer) +
      -point.multiplyPublic(_toBytes(challenge));
  return constantTimeEquals(expected.toBytes(), commitment);
}

/// The point whose form in X25519 is [publicKey]: y = (u - 1) / (u + 1).
EdwardsPoint? _edwards(List<int> publicKey, int sign) {
  final u = FieldElement.fromBytes(publicKey);
  final y = (u - FieldElement.one) * (u + FieldElement.one).inverted();
  return EdwardsPoint.fromBytes(y.toBytes()..[31] |= sign);
}

BigInt _reduced(List<int> bytes) =>
    _fromBytes(sha512.convert(bytes).bytes) % _order;

BigInt _fromBytes(List<int> bytes) {
  var value = BigInt.zero;
  for (final byte in bytes.reversed) {
    value = (value << 8) | BigInt.from(byte);
  }
  return value;
}

Uint8List _toBytes(BigInt value) {
  final bytes = Uint8List(32);
  final mask = BigInt.from(0xff);
  var rest = value;
  for (var i = 0; i < 32; i++) {
    bytes[i] = (rest & mask).toInt();
    rest >>= 8;
  }
  return bytes;
}
