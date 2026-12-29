import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'edwards.dart';
import 'field.dart';
import 'primitives.dart';

/// The byte that Signal puts in front of each public key.
const int _signalKeyType = 5;

/// A key pair of Curve25519, which agrees on secrets and also signs.
@immutable
final class CurveKeyPair {
  const CurveKeyPair({required this.privateKey, required this.publicKey});

  factory CurveKeyPair.generate() => CurveKeyPair.fromPrivate(randomBytes(32));

  factory CurveKeyPair.fromPrivate(List<int> privateKey) {
    final clamped = _clamped(privateKey);
    return CurveKeyPair(
      privateKey: clamped,
      publicKey: EdwardsPoint.multiplyBase(clamped).toMontgomery(),
    );
  }

  /// 32 bytes.
  final Uint8List privateKey;

  /// 32 bytes, without the byte for its type.
  final Uint8List publicKey;

  @override
  String toString() => 'CurveKeyPair';
}

/// The secret that two pairs share, after RFC 7748.
///
/// Throws a [CryptoFailure] for a public key that would give the same secret to
/// everybody.
Uint8List x25519(List<int> privateKey, List<int> publicKey) {
  if (publicKey.length != 32) throw const CryptoFailure('key length');
  final scalar = _clamped(privateKey);
  final u = FieldElement.fromBytes(publicKey);
  final x2 = FieldElement.one.copy();
  final z2 = FieldElement.zero.copy();
  final x3 = u.copy();
  final z3 = FieldElement.one.copy();
  var swapped = 0;
  for (var i = 254; i >= 0; i--) {
    final bit = (scalar[i >> 3] >> (i & 7)) & 1;
    FieldElement.swapIf(swapped ^ bit, x2, x3);
    FieldElement.swapIf(swapped ^ bit, z2, z3);
    swapped = bit;
    final sum2 = x2 + z2;
    final difference2 = x2 - z2;
    final aa = sum2.squared();
    final bb = difference2.squared();
    final e = aa - bb;
    final da = (x3 - z3) * sum2;
    final cb = (x3 + z3) * difference2;
    x3.replaceIf(1, (da + cb).squared());
    z3.replaceIf(1, u * (da - cb).squared());
    x2.replaceIf(1, aa * bb);
    z2.replaceIf(1, e * (aa + e.scaled(121665)));
  }
  FieldElement.swapIf(swapped, x2, x3);
  FieldElement.swapIf(swapped, z2, z3);
  final shared = (x2 * z2.inverted()).toBytes();
  if (constantTimeEquals(shared, Uint8List(32))) {
    throw const CryptoFailure('weak key');
  }
  return shared;
}

Uint8List _clamped(List<int> privateKey) {
  if (privateKey.length != 32) throw const CryptoFailure('key length');
  final clamped = Uint8List.fromList(privateKey);
  clamped[0] &= 0xf8;
  clamped[31] = (clamped[31] & 0x7f) | 0x40;
  return clamped;
}

/// A public key as Signal writes it: 33 bytes, of which the first is its type.
Uint8List toSignalKey(List<int> publicKey) => Uint8List(33)
  ..[0] = _signalKeyType
  ..setRange(1, 33, publicKey);

/// The 32 bytes of a public key that came with or without its type. Throws a
/// [CryptoFailure] for anything else.
Uint8List fromSignalKey(List<int> key) {
  if (key.length == 32) return Uint8List.fromList(key);
  if (key.length == 33 && key.first == _signalKeyType) {
    return Uint8List.fromList(key.sublist(1));
  }
  throw const CryptoFailure('key type');
}
