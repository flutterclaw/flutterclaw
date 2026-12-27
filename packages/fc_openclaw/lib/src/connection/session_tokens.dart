import 'package:logging/logging.dart';

import '../identity/secret_store.dart';
import '../models/hello.dart';
import 'profile.dart';

final _log = Logger('openclaw.tokens');

/// The stored tokens of one device at one gateway, from the view of one role.
final class SessionTokens {
  SessionTokens(
    this._store, {
    required this._gatewayId,
    required this._deviceId,
    required this._role,
  });

  /// The roles this app connects in. Tokens for others are of no use to it.
  static const _knownRoles = {OperatorProfile.roleName, NodeProfile.roleName};

  final DeviceTokenStore _store;
  final String _gatewayId;
  final String _deviceId;
  final String _role;

  /// The token for [_role] as last read or saved.
  String? _current;

  /// A token the gateway has refused. Remembered because deleting it can fail,
  /// and presenting it again and again would make a tight loop.
  String? _refused;

  /// The token for this role. Passes on what the secret store throws.
  Future<DeviceToken?> read() async {
    final token = await _read(_role);
    _current = token?.value;
    return token == null || token.value == _refused ? null : token;
  }

  /// Whether there is a token to fall back on; false if the store fails.
  Future<bool> hasOne() async {
    try {
      return await read() != null;
    } on Exception catch (error) {
      _log.warning('Could not read the device token: ${error.runtimeType}');
      return false;
    }
  }

  /// Deletes the token last used, because the gateway no longer accepts it.
  Future<void> drop() async {
    _refused = _current;
    try {
      await _store.delete(
        gatewayId: _gatewayId,
        deviceId: _deviceId,
        role: _role,
      );
    } on Exception catch (error) {
      _log.warning('Could not delete the device token: ${error.runtimeType}');
    }
  }

  /// Saves every token of [auth], also those for the other role. A failure is
  /// logged only: the connection works, and the phone has to be paired again
  /// at worst.
  Future<void> keep(GrantedAuth auth) async {
    for (final issued in auth.issuedTokens) {
      if (!_knownRoles.contains(issued.role)) continue;
      if (issued.role == _role) _current = issued.token;
      try {
        await _save(issued);
      } on Exception catch (error) {
        _log.severe('Could not save the device token: ${error.runtimeType}');
      }
    }
  }

  Future<void> _save(IssuedToken issued) async {
    final known = await _read(issued.role);
    if (known?.value == issued.token) {
      // The welcome lists the scopes of this connection. If it asked for less
      // than the token grants, saving them would lose the rest for ever.
      return;
    }
    await _store.write(
      DeviceToken(
        issued.token,
        scopes: issued.scopes,
        issuedAtMs: issued.issuedAtMs,
      ),
      gatewayId: _gatewayId,
      deviceId: _deviceId,
      role: issued.role,
    );
  }

  Future<DeviceToken?> _read(String role) =>
      _store.read(gatewayId: _gatewayId, deviceId: _deviceId, role: role);
}
