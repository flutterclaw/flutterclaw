import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;
import 'package:cryptography/dart.dart' as c;
import 'package:fc_whatsapp/src/crypto/aes.dart';
import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:test/test.dart';

import 'hex.dart';

void main() {
  final random = Random(7);
  Uint8List some(int length) => Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);

  test('SHA-256 and HMAC follow FIPS 180-2 and RFC 4231', () {
    expect(
      sha256Of(utf8.encode('abc')),
      hex('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'),
    );
    expect(
      hmacSha256(
        utf8.encode('Jefe'),
        utf8.encode('what do ya want for nothing?'),
      ),
      hex('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843'),
    );
  });

  test('HKDF follows RFC 5869', () {
    expect(
      hkdfWithBytes(
        List.filled(22, 0x0b),
        length: 42,
        salt: hex('000102030405060708090a0b0c'),
        info: hex('f0f1f2f3f4f5f6f7f8f9'),
      ),
      hex(
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
      ),
    );
    expect(
      hkdf(List.filled(22, 0x0b), length: 42),
      hex(
        '8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d'
        '9d201395faa4b61a96c8',
      ),
    );
  });

  test('AES follows FIPS 197 in both directions', () {
    void check(String key, String encrypted) {
      final block = Uint32List.fromList([
        0x00112233, 0x44556677, 0x8899aabb, 0xccddeeff, //
      ]);
      final aes = Aes(hex(key))..encryptBlock(block);
      final bytes = ByteData(16);
      for (var i = 0; i < 4; i++) {
        bytes.setUint32(4 * i, block[i]);
      }
      expect(bytes.buffer.asUint8List(), hex(encrypted));
      aes.decryptBlock(block);
      expect(block, [0x00112233, 0x44556677, 0x8899aabb, 0xccddeeff]);
    }

    check(
      '000102030405060708090a0b0c0d0e0f',
      '69c4e0d86a7b0430d8cdb78070b4c55a',
    );
    check(
      '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f',
      '8ea2b7ca516745bfeafc49904b496089',
    );
  });

  final key = hex(
    '603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4',
  );
  final plain = hex(
    '6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51'
    '30c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710',
  );

  test('CBC and CTR follow NIST SP 800-38A', () {
    final iv = hex('000102030405060708090a0b0c0d0e0f');
    final encrypted = aesCbcEncrypt(plain, key, iv);
    expect(
      encrypted.sublist(0, 64),
      hex(
        'f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d'
        '39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b',
      ),
    );
    expect(encrypted, hasLength(80));
    expect(aesCbcDecrypt(encrypted, key, iv), plain);

    final counter = hex('f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff');
    final stream = aesCtr(plain, key, counter);
    expect(
      stream,
      hex(
        '601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5'
        '2b0930daa23de94ce87017ba2d84988ddfc9c58db67aada613c2dd08457941a6',
      ),
    );
    expect(aesCtr(stream, key, counter), plain);
  });

  test('the counter of CTR runs over all of its bytes', () {
    final all = Uint8List(16)..fillRange(0, 16, 0xff);
    final stream = aesCtr(Uint8List(32), key, all);
    expect(stream.sublist(16), aesCtr(Uint8List(16), key, Uint8List(16)));
  });

  test('CBC agrees with another implementation for each length', () async {
    final other = const c.DartAesCbc(macAlgorithm: c.MacAlgorithm.empty);
    for (var length = 0; length < 70; length++) {
      final bytes = some(length);
      final iv = some(16);
      final box = await other.encrypt(
        bytes,
        secretKey: c.SecretKeyData(key),
        nonce: iv,
      );
      expect(aesCbcEncrypt(bytes, key, iv), box.cipherText);
      expect(aesCbcDecrypt(box.cipherText, key, iv), bytes);
    }
  });

  test('CBC gives the same in pieces', () {
    final bytes = some(1000);
    final iv = some(16);
    final whole = aesCbcEncrypt(bytes, key, iv);
    final encrypter = AesCbcEncrypter(key, iv);
    final decrypter = AesCbcDecrypter(key, iv);
    final encrypted = <int>[];
    final decrypted = <int>[];
    for (var at = 0; at < bytes.length; at += 37) {
      encrypted.addAll(
        encrypter.add(bytes.sublist(at, min(at + 37, bytes.length))),
      );
    }
    encrypted.addAll(encrypter.finish());
    expect(encrypted, whole);
    for (var at = 0; at < whole.length; at += 16) {
      decrypted.addAll(decrypter.add(whole.sublist(at, at + 16)));
    }
    decrypted.addAll(decrypter.finish());
    expect(decrypted, bytes);
  });

  test('CBC refuses a wrong length and a wrong padding', () {
    final iv = Uint8List(16);
    final failure = throwsA(isA<CryptoFailure>());
    expect(() => aesCbcDecrypt(const [], key, iv), failure);
    expect(() => aesCbcDecrypt(some(17), key, iv), failure);
    // A whole block of zeros in place of the padding.
    final zeros = aesCbcEncrypt(Uint8List(16), key, iv).sublist(0, 16);
    expect(() => aesCbcDecrypt(zeros, key, iv), failure);
    expect(() => aesCbcEncrypt(plain, some(31), iv), failure);
    expect(() => aesCbcEncrypt(plain, key, some(15)), failure);
  });

  test('GCM follows the cases of its specification and refuses changes', () {
    final key = hex(
      'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
    );
    final nonce = hex('cafebabefacedbaddecaf888');
    final plain = hex(
      'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
      '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39',
    );
    final aad = hex('feedfacedeadbeeffeedfacedeadbeefabaddad2');
    final encrypted = aesGcmEncrypt(plain, key, nonce, aad: aad);
    expect(
      encrypted,
      hex(
        '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
        '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662'
        '76fc6ece0f4e1768cddf8853bb2d551b',
      ),
    );
    expect(aesGcmDecrypt(encrypted, key, nonce, aad: aad), plain);
    final failure = throwsA(isA<CryptoFailure>());
    expect(() => aesGcmDecrypt(encrypted, key, nonce), failure);
    expect(
      () => aesGcmDecrypt(encrypted..[3] ^= 1, key, nonce, aad: aad),
      failure,
    );
    expect(() => aesGcmDecrypt(some(15), key, nonce), failure);
    expect(
      aesGcmDecrypt(aesGcmEncrypt(const [], key, nonce), key, nonce),
      isEmpty,
    );
  });

  test('PBKDF2 gives the known values', () async {
    expect(
      await pbkdf2(
        utf8.encode('password'),
        utf8.encode('salt'),
        iterations: 4096,
        length: 32,
      ),
      hex('c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a'),
    );
  });

  test('comparing finds each difference', () {
    expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
    expect(constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
    expect(constantTimeEquals([1, 2], [1, 2, 0]), isFalse);
  });

  test('random bytes do not repeat', () {
    expect(randomBytes(32), isNot(randomBytes(32)));
    expect(randomBytes(5), hasLength(5));
  });
}
