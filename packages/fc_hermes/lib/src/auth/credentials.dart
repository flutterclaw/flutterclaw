import 'package:fc_core/fc_core.dart';

/// What proves to one server who we are.
sealed class HermesCredentials {
  const HermesCredentials();

  /// Reads what [toJson] wrote. Null if it cannot be used.
  static HermesCredentials? fromJson(JsonMap json) {
    switch (json.str('kind')) {
      case 'key':
        final key = json.text('key');
        return key == null ? null : AccessKeyCredentials(key);
      case 'sign_in':
        final access = json.text('access_token');
        final expires = json.integer('expires_at');
        if (access == null || expires == null) return null;
        return SignInCredentials(
          accessToken: access,
          refreshToken: json.text('refresh_token'),
          expiresAt: dateTimeFromEpochSeconds(expires),
          provider: json.str('provider') ?? '',
          userId: json.str('user_id') ?? '',
          loginId: json.text('login_id'),
        );
    }
    return null;
  }

  /// Contains secrets: only for a store that protects them.
  JsonMap toJson();
}

/// A key of the server itself, as used by servers that only listen on their
/// own machine and are reached through a tunnel.
final class AccessKeyCredentials extends HermesCredentials {
  const AccessKeyCredentials(this.key);

  final String key;

  @override
  JsonMap toJson() => {'kind': 'key', 'key': key};

  @override
  String toString() => 'AccessKeyCredentials';
}

/// A person who signed in through the browser.
final class SignInCredentials extends HermesCredentials {
  const SignInCredentials({
    required this.accessToken,
    required this.expiresAt,
    required this.provider,
    required this.userId,
    this.refreshToken,
    this.loginId,
  });

  /// Reads the answer of the token endpoints. Throws [JsonShapeError] if it is
  /// not one.
  factory SignInCredentials.fromAnswer(
    JsonMap json, {
    String? loginId,
    SignInCredentials? previous,
  }) => SignInCredentials(
    accessToken: json.requireStr('access_token'),
    refreshToken: json.text('refresh_token') ?? previous?.refreshToken,
    expiresAt: dateTimeFromEpochSeconds(json.requireInt('expires_at')),
    provider: json.str('provider') ?? previous?.provider ?? '',
    userId: json.str('user_id') ?? previous?.userId ?? '',
    loginId: loginId ?? previous?.loginId,
  );

  final String accessToken;

  /// Valid once: every renewal brings a new one.
  final String? refreshToken;
  final DateTime expiresAt;

  /// Which of the server's sign-in methods was used.
  final String provider;
  final String userId;

  /// Names this sign-in when it is ended, so that its sockets close too.
  final String? loginId;

  @override
  JsonMap toJson() => {
    'kind': 'sign_in',
    'access_token': accessToken,
    'refresh_token': ?refreshToken,
    'expires_at': expiresAt.millisecondsSinceEpoch ~/ 1000,
    'provider': provider,
    'user_id': userId,
    'login_id': ?loginId,
  };

  @override
  String toString() => 'SignInCredentials($provider)';
}

/// Keeps the credentials of one server, in the keychain of the phone.
///
/// When [write] completes the value must be safe: a renewed token that is lost
/// signs the user out.
abstract interface class CredentialStore {
  Future<HermesCredentials?> read();

  /// Null removes them.
  Future<void> write(HermesCredentials? credentials);
}

/// Forgets everything with the process. For tests and one-time connections.
final class MemoryCredentialStore implements CredentialStore {
  MemoryCredentialStore([this.credentials]);

  HermesCredentials? credentials;

  @override
  Future<HermesCredentials?> read() async => credentials;

  @override
  Future<void> write(HermesCredentials? credentials) async =>
      this.credentials = credentials;
}
