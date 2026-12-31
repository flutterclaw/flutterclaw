import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

/// The sign-in with Google as far as a browser takes it, for a program on a
/// phone (OAuth with PKCE, RFC 7636 and 8252). The account is added with
/// [GoogleGrant] and the code the browser came back with.
final class GoogleSignIn {
  /// [clientId] is the one of an iOS client, which has no secret.
  GoogleSignIn(this.clientId)
    : _verifier = randomToken(),
      _state = randomToken();

  static const String _suffix = '.apps.googleusercontent.com';

  final String clientId;
  final String _verifier;
  final String _state;

  /// The scheme of the address the browser is sent back to.
  String get scheme =>
      'com.googleusercontent.apps.'
      '${clientId.substring(0, clientId.length - _suffix.length)}';

  static bool isClientId(String id) =>
      id.length > _suffix.length && id.endsWith(_suffix);

  String get _redirect => '$scheme:/oauth2redirect';

  /// The page to show.
  Uri get page => Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
    'client_id': clientId,
    'redirect_uri': _redirect,
    'response_type': 'code',
    'scope': 'openid email profile https://mail.google.com/',
    'state': _state,
    'code_challenge': base64UrlNoPad(
      sha256.convert(ascii.encode(_verifier)).bytes,
    ),
    'code_challenge_method': 'S256',
  });

  /// What [address] grants. Null when the user said no, or when it is not the
  /// answer to [page].
  GoogleGrant? grantOf(Uri address) {
    final code = address.queryParameters['code'] ?? '';
    return address.scheme == scheme &&
            address.queryParameters['state'] == _state &&
            code.isNotEmpty
        ? GoogleGrant(
            clientId: clientId,
            code: code,
            verifier: _verifier,
            redirect: _redirect,
          )
        : null;
  }
}

/// What the browser came back with, to be traded for tokens once.
final class GoogleGrant {
  const GoogleGrant({
    required this.clientId,
    required this.code,
    required this.verifier,
    required this.redirect,
  });

  final String clientId;
  final String code;
  final String verifier;
  final String redirect;

  @override
  String toString() => 'GoogleGrant';
}
