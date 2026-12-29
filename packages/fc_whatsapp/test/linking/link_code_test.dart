import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/linking/link_code.dart';
import 'package:test/test.dart';

import '../crypto/hex.dart';

/// Worked out once with the crypto library of Node, from the description of the
/// steps and not with this code.
final Map<String, Object?> _vector = jsonDecode(
  File('test/vectors/link_code.json').readAsStringSync(),
) as Map<String, Object?>;

Uint8List _bytes(String name) => hex(_vector[name]! as String);

void main() {
  final code = _vector['code']! as String;

  test('writes five bytes as a code', () {
    for (final pair in _vector['codes']! as List) {
      final [bytes, code] = (pair as List).cast<String>();
      expect(linkCodeOf(hex(bytes)), code);
    }
    expect(newLinkCode(), hasLength(8));
  });

  test('hides a key with the code', () async {
    final pair = CurveKeyPair.fromPrivate(_bytes('ephemeral'));
    final wrapped = await wrapWithCode(
      code,
      pair.publicKey,
      salt: _bytes('salt'),
      counter: _bytes('iv'),
    );
    expect(wrapped, _bytes('wrapped'));
    expect(await unwrapWithCode(code, wrapped), pair.publicKey);
    expect(await unwrapWithCode('ABCD1235', wrapped), isNot(pair.publicKey));
  });

  test('does not take a key of another length', () {
    for (final length in [0, 48, 79, 81]) {
      expect(
        unwrapWithCode(code, Uint8List(length)),
        throwsA(isA<CryptoFailure>()),
      );
    }
  });

  test('works out the secret, and tells it to the phone of the owner', () {
    final finish = LinkCodeFinish.between(
      ephemeral: CurveKeyPair.fromPrivate(_bytes('ephemeral')),
      identity: CurveKeyPair.fromPrivate(_bytes('identity')),
      primaryEphemeral: _bytes('primaryEphemeral'),
      primaryIdentity: _bytes('primaryIdentity'),
      random: _bytes('random'),
      salt: _bytes('bundleSalt'),
      nonce: _bytes('nonce'),
    );
    expect(finish.bundle, _bytes('bundle'));
    expect(finish.advSecret, _bytes('advSecret'));
  });

  test('does not take a key that gives the secret away', () {
    expect(
      () => LinkCodeFinish.between(
        ephemeral: CurveKeyPair.generate(),
        identity: CurveKeyPair.generate(),
        primaryEphemeral: Uint8List(32),
        primaryIdentity: CurveKeyPair.generate().publicKey,
      ),
      throwsA(isA<CryptoFailure>()),
    );
  });
}
