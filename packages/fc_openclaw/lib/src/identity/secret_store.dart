import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Where private keys and tokens live: the keychain or keystore in the app, a
/// map in tests. Implementations must never write values in clear text.
abstract interface class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  /// Removes [key]; does nothing if it is absent.
  Future<void> delete(String key);
}

/// [SecretStore] that forgets everything when the process ends.
final class MemorySecretStore implements SecretStore {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

/// A token the gateway issued to this device for one role.
@immutable
final class DeviceToken {
  const DeviceToken(this.value, {this.scopes = const [], this.issuedAtMs});

  final String value;

  /// What the gateway granted with it.
  final List<String> scopes;
  final int? issuedAtMs;
}

/// Keeps one [DeviceToken] per gateway, device and role.
///
/// Tokens are bound to the gateway that issued them: sending one elsewhere
/// would hand a stranger the keys to it.
final class DeviceTokenStore {
  const DeviceTokenStore(this._secrets);

  final SecretStore _secrets;

  Future<DeviceToken?> read({
    required String gatewayId,
    required String deviceId,
    required String role,
  }) async {
    final json = tryDecodeJsonObject(
      await _secrets.read(_key(gatewayId, deviceId, role)),
    );
    final value = json?.text('token');
    if (json == null || value == null) return null;
    return DeviceToken(
      value,
      scopes: json.strings('scopes'),
      issuedAtMs: json.integer('issuedAtMs'),
    );
  }

  Future<void> write(
    DeviceToken token, {
    required String gatewayId,
    required String deviceId,
    required String role,
  }) => _secrets.write(
    _key(gatewayId, deviceId, role),
    jsonEncode(
      withoutNulls({
        'token': token.value,
        'scopes': token.scopes,
        'issuedAtMs': token.issuedAtMs,
      }),
    ),
  );

  Future<void> delete({
    required String gatewayId,
    required String deviceId,
    required String role,
  }) => _secrets.delete(_key(gatewayId, deviceId, role));

  /// Hashed because keychains restrict key length and characters.
  static String _key(String gatewayId, String deviceId, String role) {
    final digest = sha256.convert(utf8.encode('$gatewayId\n$deviceId'));
    return 'openclaw.token.${digest.toString().substring(0, 32)}.$role';
  }
}
