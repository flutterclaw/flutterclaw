import 'package:fc_core/fc_core.dart';

/// Permission for one chat of one agent to run commands here.
final class DeviceShellGrant {
  const DeviceShellGrant._({
    required this.token,
    required this.sessionId,
    required this.profile,
    required this.isOnce,
    required this.expiresAt,
    required this._requestId,
  });

  final String token;
  final String sessionId;
  final String? profile;

  /// For a single action, which can take several commands.
  final bool isOnce;
  final DateTime expiresAt;
  final String _requestId;
}

/// The grants in force. They live in memory only, so a restart of the app ends
/// them all.
final class GrantBook {
  GrantBook(this._clock);

  static const Duration lifetime = Duration(hours: 12);

  final Clock _clock;
  final Map<String, DeviceShellGrant> _grants = {};

  Iterable<DeviceShellGrant> get live {
    _dropExpired();
    return _grants.values;
  }

  DeviceShellGrant issue({
    required String sessionId,
    required String? profile,
    required bool isOnce,
    required String requestId,
  }) {
    _dropExpired();
    final grant = DeviceShellGrant._(
      token: base64UrlNoPad(randomBytes(24)),
      sessionId: sessionId,
      profile: profile,
      isOnce: isOnce,
      expiresAt: _clock.now().add(lifetime),
      requestId: requestId,
    );
    return _grants[grant.token] = grant;
  }

  /// Throws an [RpcError] that makes the server ask the user once more.
  void check(String token, {required String sessionId, String? profile}) {
    final grant = _grants[token];
    if (grant == null) {
      throw refusal('Unknown grant: the user has not allowed this action.');
    }
    if (!grant.expiresAt.isAfter(_clock.now())) {
      _grants.remove(token);
      throw refusal('The grant has expired.');
    }
    if (grant.sessionId != sessionId || grant.profile != profile) {
      throw refusal('The grant belongs to another chat.');
    }
  }

  bool release(String token, {required String sessionId, String? profile}) {
    final grant = _grants[token];
    if (grant == null ||
        grant.sessionId != sessionId ||
        grant.profile != profile) {
      return false;
    }
    _grants.remove(token);
    return true;
  }

  /// The server gave up on a question that had just been answered.
  void revokeRequest(String requestId) =>
      _grants.removeWhere((_, grant) => grant._requestId == requestId);

  void revokeWhere(bool Function(DeviceShellGrant grant) test) =>
      _grants.removeWhere((_, grant) => test(grant));

  void _dropExpired() {
    final now = _clock.now();
    _grants.removeWhere((_, grant) => !grant.expiresAt.isAfter(now));
  }

  static RpcError refusal(String message) => RpcError(4403, message);
}
