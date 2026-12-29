import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../crypto/primitives.dart';

/// Without I, O, U and 0, which people mix up with others.
const String _letters = '123456789ABCDEFGHJKLMNPQRSTVWXYZ';

/// A new code of eight characters, which the owner types in WhatsApp. It is made
/// here and never goes to the server.
String newLinkCode() => linkCodeOf(randomBytes(5));

/// The code for five bytes: five bits for each character.
@visibleForTesting
String linkCodeOf(Uint8List bytes) {
  final value = bytes.fold(BigInt.zero, (sum, byte) {
    return (sum << 8) | BigInt.from(byte);
  });
  return String.fromCharCodes([
    for (var shift = 35; shift >= 0; shift -= 5)
      _letters.codeUnitAt(((value >> shift) & BigInt.from(31)).toInt()),
  ]);
}

/// Encrypts a public key with the [code]: the salt, the counter, and the key.
///
/// The code is short, so trying all of them has to be made slow.
Future<Uint8List> wrapWithCode(
  String code,
  Uint8List publicKey, {
  Uint8List? salt,
  Uint8List? counter,
}) async {
  salt ??= randomBytes(32);
  counter ??= randomBytes(16);
  final key = await _keyOf(code, salt);
  return Uint8List.fromList([
    ...salt,
    ...counter,
    ...aesCtr(publicKey, key, counter),
  ]);
}

/// The way back. With another code it gives another key, and nothing tells so.
/// Throws a [CryptoFailure] when [wrapped] has the wrong length.
Future<Uint8List> unwrapWithCode(String code, Uint8List wrapped) async {
  if (wrapped.length != 80) throw const CryptoFailure('wrapped key');
  final key = await _keyOf(code, wrapped.sublist(0, 32));
  return aesCtr(wrapped.sublist(48), key, wrapped.sublist(32, 48));
}

Future<Uint8List> _keyOf(String code, Uint8List salt) =>
    pbkdf2(utf8.encode(code), salt, iterations: 2 << 16, length: 32);

/// The end of linking with a code.
///
/// Both sides showed each other a key for this link only, hidden by the code. With
/// what these two share, this phone hides both identities and something random.
/// Only the phone of the owner can read that, and then both can work out the secret
/// that the confirmation has to be signed with.
@immutable
final class LinkCodeFinish {
  const LinkCodeFinish({required this.bundle, required this.advSecret});

  /// [ephemeral] is the pair for this link, and [primaryEphemeral] and
  /// [primaryIdentity] are the keys of the phone of the owner. [random], [salt] and
  /// [nonce] are only given by a test.
  ///
  /// Throws a [CryptoFailure] when the phone of the owner sent a weak key.
  factory LinkCodeFinish.between({
    required CurveKeyPair ephemeral,
    required CurveKeyPair identity,
    required Uint8List primaryEphemeral,
    required Uint8List primaryIdentity,
    Uint8List? random,
    Uint8List? salt,
    Uint8List? nonce,
  }) {
    random ??= randomBytes(32);
    salt ??= randomBytes(32);
    nonce ??= randomBytes(12);
    final shared = x25519(ephemeral.privateKey, primaryEphemeral);
    final sharedIdentity = x25519(identity.privateKey, primaryIdentity);
    final bundleKey = hkdf(shared, length: 32, salt: salt, info: bundleInfo);
    return LinkCodeFinish(
      bundle: Uint8List.fromList([
        ...salt,
        ...nonce,
        ...aesGcmEncrypt(
          [...identity.publicKey, ...primaryIdentity, ...random],
          bundleKey,
          nonce,
        ),
      ]),
      advSecret: hkdf(
        [...shared, ...sharedIdentity, ...random],
        length: 32,
        info: secretInfo,
      ),
    );
  }

  static const bundleInfo = 'link_code_pairing_key_bundle_encryption_key';
  static const secretInfo = 'adv_secret';

  final Uint8List bundle;

  /// See `DeviceLink.advSecret`.
  final Uint8List advSecret;
}
