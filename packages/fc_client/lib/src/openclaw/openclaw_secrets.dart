import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import '../ports/key_store.dart';

/// What this phone keeps of one gateway in the keychain.
///
/// Every entry is under `openclaw.<key id of the machine>.`, so that each machine has an
/// identity of its own and removing one removes nothing of another.
final class OpenClawSecrets implements SecretStore {
  OpenClawSecrets(this._keys, this.machineId);

  final KeyStore _keys;
  final String machineId;

  /// Names written through this object, so that they can be removed.
  static const _entries = [
    'openclaw.device.seed',
    _credential,
    _target,
    _paired,
  ];
  static const _credential = 'credential';
  static const _target = 'target';
  static const _paired = 'paired';

  String _name(String key) => 'openclaw.$machineId.$key';

  @override
  Future<String?> read(String key) => _keys.read(_name(key));

  @override
  Future<void> write(String key, String value) =>
      _keys.write(_name(key), value);

  @override
  Future<void> delete(String key) => _keys.delete(_name(key));

  /// The token or password the user signed in with. A setup code works once and
  /// is never kept.
  Future<GatewayCredential?> credential() async {
    final json = tryDecodeJsonObject(await read(_credential));
    final value = json?.text('value');
    if (value == null) return null;
    return switch (json!.str('kind')) {
      'password' => SharedPassword(value),
      'token' => SharedToken(value),
      _ => null,
    };
  }

  Future<void> saveCredential(GatewayCredential? credential) =>
      switch (credential) {
        SharedToken(:final token) => write(
          _credential,
          jsonEncode({'kind': 'token', 'value': token}),
        ),
        SharedPassword(:final password) => write(
          _credential,
          jsonEncode({'kind': 'password', 'value': password}),
        ),
        _ => delete(_credential),
      };

  /// Other addresses and the certificate that a setup code named.
  Future<({List<String> addresses, String? tlsFingerprint})> target() async {
    final json = tryDecodeJsonObject(await read(_target));
    return (
      addresses: json?.strings('addresses') ?? const [],
      tlsFingerprint: json?.text('tlsFingerprint'),
    );
  }

  Future<void> saveTarget(Iterable<String> addresses, String? tlsFingerprint) =>
      write(
        _target,
        jsonEncode(
          withoutNulls({
            'addresses': [...addresses],
            'tlsFingerprint': tlsFingerprint,
          }),
        ),
      );

  /// Whether a sign-in has succeeded and was not ended.
  Future<bool> isSignedIn() async => await read(_paired) != null;

  Future<void> markSignedIn() => write(_paired, '1');

  /// Deletes everything, the device identity and its tokens included.
  Future<void> forget(Iterable<String> deviceTokenRoles) async {
    final seed = await read(_entries.first);
    if (seed != null) {
      final identity = await DeviceIdentity.load(this);
      final tokens = DeviceTokenStore(this);
      for (final role in deviceTokenRoles) {
        await tokens.delete(
          gatewayId: machineId,
          deviceId: identity.deviceId,
          role: role,
        );
      }
    }
    for (final entry in _entries) {
      await delete(entry);
    }
  }
}
