import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:fc_core/fc_core.dart';

import 'device_signature.dart';
import 'secret_store.dart';

/// The Ed25519 key pair that is this phone, as far as a gateway is concerned.
///
/// One identity serves both roles and every gateway. Losing it means pairing
/// again everywhere.
final class DeviceIdentity {
  DeviceIdentity._(this._keyPair, this._publicKeyBytes);

  static const _storeKey = 'openclaw.device.seed';
  static final _algorithm = Ed25519();

  final SimpleKeyPair _keyPair;
  final Uint8List _publicKeyBytes;

  /// Unpadded base64url of the raw public key.
  late final String publicKey = base64UrlNoPad(_publicKeyBytes);

  /// Hex SHA-256 of the raw public key.
  late final String deviceId = sha256.convert(_publicKeyBytes).toString();

  /// The identity whose private key is [seed], 32 bytes.
  static Future<DeviceIdentity> fromSeed(List<int> seed) async {
    if (seed.length != 32) {
      throw ArgumentError.value(seed.length, 'seed.length', 'must be 32');
    }
    final pair = await _algorithm.newKeyPairFromSeed(seed);
    final public = await pair.extractPublicKey();
    return DeviceIdentity._(pair, Uint8List.fromList(public.bytes));
  }

  /// Loads the identity from [store], creating and saving one on first use.
  /// Load it once and share it: two first calls at the same time would create
  /// two identities, one of which is lost.
  ///
  /// A stored value that cannot be read throws [StateError]: replacing it
  /// silently would unpair the phone from every gateway.
  static Future<DeviceIdentity> load(SecretStore store) async {
    final saved = await store.read(_storeKey);
    if (saved != null) {
      final seed = _decodeSeed(saved);
      if (seed == null) {
        throw StateError('The stored device key is damaged');
      }
      return fromSeed(seed);
    }
    final seed = randomBytes(32);
    await store.write(_storeKey, base64UrlNoPad(seed));
    return fromSeed(seed);
  }

  /// Removes the identity from [store]. Every gateway will see a new device.
  static Future<void> forget(SecretStore store) => store.delete(_storeKey);

  /// Signs [payload] and returns the signature as unpadded base64url.
  Future<String> sign(String payload) async {
    final signature = await _algorithm.sign(
      utf8.encode(payload),
      keyPair: _keyPair,
    );
    return base64UrlNoPad(signature.bytes);
  }

  /// The `device` member of a connect request.
  Future<JsonMap> prove(SignedConnect fields) async => {
    'id': deviceId,
    'publicKey': publicKey,
    'signature': await sign(fields.v3),
    'signedAt': fields.signedAtMs,
    'nonce': fields.nonce,
  };

  static List<int>? _decodeSeed(String saved) {
    try {
      final seed = base64UrlDecodeLenient(saved);
      return seed.length == 32 ? seed : null;
    } on FormatException {
      return null;
    }
  }
}
