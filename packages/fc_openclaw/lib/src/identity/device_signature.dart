/// The fields a device signs to prove that it holds its private key.
final class SignedConnect {
  const SignedConnect({
    required this.deviceId,
    required this.clientId,
    required this.clientMode,
    required this.role,
    required this.scopes,
    required this.signedAtMs,
    required this.token,
    required this.nonce,
    required this.platform,
    required this.deviceFamily,
  });

  final String deviceId;
  final String clientId;
  final String clientMode;
  final String role;

  /// In the order in which the request lists them.
  final List<String> scopes;

  /// Epoch milliseconds, taken from the gateway's challenge so that a phone
  /// with a wrong clock can still connect.
  final int signedAtMs;

  /// The token, device token or bootstrap token of the request. A password is
  /// never signed; use the empty string for it.
  final String token;
  final String nonce;
  final String? platform;
  final String? deviceFamily;

  /// Current format. Covers platform and device family.
  String get v3 => [
    'v3',
    ..._common,
    _normalized(platform),
    _normalized(deviceFamily),
  ].join('|');

  /// Older format, accepted by every gateway of protocol 4.
  String get v2 => ['v2', ..._common].join('|');

  List<String> get _common => [
    deviceId,
    clientId,
    clientMode,
    role,
    scopes.join(','),
    '$signedAtMs',
    token,
    nonce,
  ];

  /// Lower-cases ASCII only: the gateway does the same, and a full Unicode
  /// lower-casing would give other bytes for some device names.
  static String _normalized(String? value) =>
      (value ?? '').trim().replaceAllMapped(
        RegExp('[A-Z]'),
        (m) => String.fromCharCode(m[0]!.codeUnitAt(0) + 32),
      );
}
