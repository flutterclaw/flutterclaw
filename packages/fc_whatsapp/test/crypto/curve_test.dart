import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as c;
import 'package:cryptography/dart.dart' as c;
import 'package:fc_whatsapp/src/crypto/edwards.dart';
import 'package:fc_whatsapp/src/crypto/field.dart';
import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/crypto/xeddsa.dart';
import 'package:test/test.dart';

import 'hex.dart';

void main() {
  final random = Random(11);
  Uint8List some(int length) => Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);

  group('X25519', () {
    test('follows RFC 7748', () {
      expect(
        x25519(
          hex(
            'a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4',
          ),
          hex(
            'e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c',
          ),
        ),
        hex('c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552'),
      );
      final alice = CurveKeyPair.fromPrivate(
        hex('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a'),
      );
      final bob = CurveKeyPair.fromPrivate(
        hex('5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb'),
      );
      expect(
        alice.publicKey,
        hex('8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a'),
      );
      expect(
        bob.publicKey,
        hex('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f'),
      );
      final shared = hex(
        '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742',
      );
      expect(x25519(alice.privateKey, bob.publicKey), shared);
      expect(x25519(bob.privateKey, alice.publicKey), shared);
    });

    test('gives the known value after a thousand rounds', () {
      var k = Uint8List(32)..[0] = 9;
      var u = k;
      for (var i = 0; i < 1000; i++) {
        final next = x25519(k, u);
        u = k;
        k = next;
      }
      expect(
        k,
        hex('684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51'),
      );
    });

    test('agrees with another implementation', () async {
      const other = c.DartX25519();
      for (var i = 0; i < 50; i++) {
        final seed = some(32);
        final pair = CurveKeyPair.fromPrivate(seed);
        final theirs = await (await other.newKeyPairFromSeed(seed)).extract();
        expect(pair.publicKey, theirs.publicKey.bytes);
        final remote = some(32);
        expect(
          x25519(seed, remote),
          await other
              .sharedSecretSync(
                keyPairData: theirs,
                remotePublicKey: c.SimplePublicKey(
                  remote,
                  type: c.KeyPairType.x25519,
                ),
              )
              .extractBytes(),
        );
      }
    });

    test('refuses keys that give everybody the same secret', () {
      final pair = CurveKeyPair.generate();
      final failure = throwsA(isA<CryptoFailure>());
      expect(() => x25519(pair.privateKey, Uint8List(32)), failure);
      expect(() => x25519(pair.privateKey, Uint8List(32)..[0] = 1), failure);
      expect(() => x25519(pair.privateKey, Uint8List(31)), failure);
    });

    test('a key of Signal has its type in front', () {
      final pair = CurveKeyPair.generate();
      final written = toSignalKey(pair.publicKey);
      expect(written, [5, ...pair.publicKey]);
      expect(fromSignalKey(written), pair.publicKey);
      expect(fromSignalKey(pair.publicKey), pair.publicKey);
      expect(
        () => fromSignalKey(written..[0] = 4),
        throwsA(isA<CryptoFailure>()),
      );
      expect('$pair', 'CurveKeyPair');
    });
  });

  group('the field', () {
    test('writes each number in its smallest form', () {
      final prime = (BigInt.one << 255) - BigInt.from(19);
      Uint8List bytesOf(BigInt value) => Uint8List.fromList([
        for (var i = 0; i < 32; i++)
          ((value >> (8 * i)) & BigInt.from(255)).toInt(),
      ]);
      for (var i = -3; i < 19; i++) {
        final value = prime + BigInt.from(i);
        expect(
          FieldElement.fromBytes(bytesOf(value)).toBytes(),
          bytesOf(value % prime),
        );
      }
      BigInt valueOf(Uint8List bytes) =>
          FieldElement.fromBytes(bytes)
              .toBytes()
              .reversed
              .fold(BigInt.zero, (sum, byte) => (sum << 8) + BigInt.from(byte));
      for (var i = 0; i < 200; i++) {
        // Many ones, where a carry goes wrong most easily.
        final a = i.isEven ? some(32) : (Uint8List(32)..fillRange(0, 32, 255));
        final b = some(32);
        final (x, y) = (FieldElement.fromBytes(a), FieldElement.fromBytes(b));
        final (m, n) = (valueOf(a), valueOf(b));
        expect((x * y).toBytes(), bytesOf(m * n % prime));
        expect((x - y).toBytes(), bytesOf((m - n) % prime));
        final sum = x + y + x + y;
        expect(
          (sum * sum).toBytes(),
          bytesOf((BigInt.from(4) * (m + n) * (m + n)) % prime),
        );
        expect(
          (-sum * sum).toBytes(),
          bytesOf(-(BigInt.from(4) * (m + n) * (m + n)) % prime),
        );
      }
    });
  });

  group('Ed25519', () {
    test('makes the public keys of RFC 8032', () {
      void check(String seed, String publicKey) {
        final scalar = Uint8List.fromList(
          sha512.convert(hex(seed)).bytes.sublist(0, 32),
        );
        scalar[0] &= 0xf8;
        scalar[31] = (scalar[31] & 0x7f) | 0x40;
        final point = EdwardsPoint.multiplyBase(scalar);
        expect(point.toBytes(), hex(publicKey));
        expect(
          EdwardsPoint.base.multiplyPublic(scalar).toBytes(),
          hex(publicKey),
        );
        expect(
          EdwardsPoint.fromBytes(hex(publicKey))!.toBytes(),
          hex(publicKey),
        );
      }

      check(
        '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60',
        'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a',
      );
      check(
        '4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb',
        '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c',
      );
    });

    test('refuses bytes that are no point', () {
      expect(EdwardsPoint.fromBytes(Uint8List(32)..[0] = 2), isNull);
      expect(
        EdwardsPoint.fromBytes(Uint8List(32)..fillRange(0, 32, 0xff)),
        isNull,
      );
      expect(EdwardsPoint.fromBytes(Uint8List(31)), isNull);
    });
  });

  group('XEdDSA', () {
    test('signatures hold for their message and key only', () {
      for (var i = 0; i < 20; i++) {
        final pair = CurveKeyPair.generate();
        final message = some(i * 7);
        final signature = xeddsaSign(pair.privateKey, message);
        expect(xeddsaVerify(pair.publicKey, message, signature), isTrue);
        expect(
          xeddsaVerify(pair.publicKey, [...message, 0], signature),
          isFalse,
        );
        expect(
          xeddsaVerify(CurveKeyPair.generate().publicKey, message, signature),
          isFalse,
        );
        for (final at in [0, 31, 32, 63]) {
          final changed = Uint8List.fromList(signature)..[at] ^= 0x40;
          expect(xeddsaVerify(pair.publicKey, message, changed), isFalse);
        }
        expect(xeddsaSign(pair.privateKey, message), isNot(signature));
      }
    });

    test('an implementation of Ed25519 accepts them', () async {
      final other = c.DartEd25519();
      final signs = <int>{};
      for (var i = 0; i < 12; i++) {
        final pair = CurveKeyPair.generate();
        final message = some(50);
        final signature = xeddsaSign(pair.privateKey, message);
        final sign = signature[63] & 0x80;
        signs.add(sign);
        final prime = (BigInt.one << 255) - BigInt.from(19);
        final u = pair.publicKey.reversed.fold(
          BigInt.zero,
          (sum, byte) => (sum << 8) + BigInt.from(byte),
        );
        final y = (u - BigInt.one) * (u + BigInt.one).modInverse(prime) % prime;
        final publicKey = [
          for (var i = 0; i < 32; i++)
            ((y >> (8 * i)) & BigInt.from(255)).toInt(),
        ]..[31] |= sign;
        expect(
          await other.verify(
            message,
            signature: c.Signature(
              Uint8List.fromList(signature)..[63] &= 0x7f,
              publicKey: c.SimplePublicKey(
                publicKey,
                type: c.KeyPairType.ed25519,
              ),
            ),
          ),
          isTrue,
        );
      }
      // Both signs of a public key came up, or the test says little.
      expect(signs, hasLength(2));
    });

    test('nothing from outside makes it throw', () {
      final pair = CurveKeyPair.generate();
      final signature = xeddsaSign(pair.privateKey, [1]);
      expect(xeddsaVerify(const [], [1], signature), isFalse);
      expect(xeddsaVerify(pair.publicKey, [1], const []), isFalse);
      final minusOne = Uint8List(32)..fillRange(0, 32, 0xff);
      minusOne[0] = 0xec;
      minusOne[31] = 0x7f;
      expect(xeddsaVerify(minusOne, [1], signature), isFalse);
      expect(
        xeddsaVerify(pair.publicKey, [
          1,
        ], Uint8List(64)..fillRange(0, 64, 0xff)),
        isFalse,
      );
    });
  });
}
