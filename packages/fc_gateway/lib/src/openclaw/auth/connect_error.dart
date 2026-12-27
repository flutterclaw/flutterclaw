import '../wire/errors.dart';

/// Ends a handshake: the client gets [error] as its answer, then the close
/// frame.
final class ConnectError implements Exception {
  ConnectError(this.error, {this.closeCode = 1008, String? closeReason})
    : closeReason = closeReason ?? error.message,
      isWaiting = false;

  /// The client stays connected until the owner has decided.
  ConnectError.waiting(this.error, {required this.closeReason})
    : closeCode = 1008,
      isWaiting = true;

  final OpenClawError error;
  final int closeCode;
  final String closeReason;
  final bool isWaiting;
}

/// A credential that did not work, in the words of the reference server.
/// Clients decide by them whether to try again, to ask the user or to stop.
enum AuthFailure {
  tokenMissing(
    'token_missing',
    'AUTH_TOKEN_MISSING',
    'update_auth_configuration',
  ),
  tokenMismatch(
    'token_mismatch',
    'AUTH_TOKEN_MISMATCH',
    'update_auth_credentials',
  ),
  passwordMismatch(
    'password_mismatch',
    'AUTH_PASSWORD_MISMATCH',
    'update_auth_credentials',
  ),
  deviceTokenMismatch(
    'device_token_mismatch',
    'AUTH_DEVICE_TOKEN_MISMATCH',
    'update_auth_credentials',
  ),
  scopeMismatch(
    'scope_mismatch',
    'AUTH_SCOPE_MISMATCH',
    'review_auth_configuration',
  ),
  setupCodeInvalid(
    'bootstrap_token_invalid',
    'AUTH_BOOTSTRAP_TOKEN_INVALID',
    'review_auth_configuration',
  );

  const AuthFailure(this.reason, this.code, this.nextStep);

  final String reason;
  final String code;
  final String nextStep;

  /// With [hint], what the user can do about it.
  ///
  /// [canUseDeviceToken] tells a client to try the token it was given when it
  /// was paired.
  ConnectError error({required String hint, bool canUseDeviceToken = false}) {
    final message = switch (this) {
      tokenMissing => 'unauthorized: gateway token missing ($hint)',
      tokenMismatch => 'unauthorized: gateway token mismatch ($hint)',
      passwordMismatch => 'unauthorized: gateway password mismatch ($hint)',
      deviceTokenMismatch =>
        'unauthorized: device token mismatch (rotate/reissue device token)',
      scopeMismatch =>
        'unauthorized: device token scope mismatch '
            '(re-pair or approve scope upgrade)',
      setupCodeInvalid =>
        'unauthorized: setup code invalid, expired, revoked, or already used '
            '(create a new code; review `openclaw devices list`)',
    };
    return ConnectError(
      OpenClawError.invalid(
        message,
        details: {
          'code': code,
          'authReason': reason,
          'canRetryWithDeviceToken': canUseDeviceToken,
          'recommendedNextStep': canUseDeviceToken
              ? 'retry_with_device_token'
              : nextStep,
        },
      ),
    );
  }
}
