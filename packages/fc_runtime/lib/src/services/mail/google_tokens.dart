import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';
import 'package:http/http.dart' as http;

import '../../api/google_sign_in.dart';

/// Trades what Google granted for tokens.
///
/// What is stored for an account is the refresh token together with the client
/// it was given to. Access tokens live an hour and stay in memory.
final class GoogleTokens {
  GoogleTokens(this._http, this._now);

  static final Uri _endpoint = Uri.https('oauth2.googleapis.com', '/token');
  static const Duration _timeout = Duration(seconds: 30);

  /// Early enough for the connection that is about to be made.
  static const Duration _spare = Duration(minutes: 5);

  final http.Client _http;
  final DateTime Function() _now;
  final Map<String, ({String token, DateTime until})> _access = {};

  /// The address, the name, what to store, and the first access token.
  Future<({String address, String name, String secret, String token})> redeem(
    GoogleGrant grant,
  ) async {
    final answer = await _ask({
      'grant_type': 'authorization_code',
      'client_id': grant.clientId,
      'code': grant.code,
      'code_verifier': grant.verifier,
      'redirect_uri': grant.redirect,
    });
    final refresh = answer.text('refresh_token');
    final token = answer.text('access_token');
    final claims = _claimsIn(answer.text('id_token'));
    final address = claims?.text('email');
    // The user can leave a box of the consent screen unticked.
    final mayMail = (answer.str('scope') ?? '')
        .split(' ')
        .contains('https://mail.google.com/');
    if (refresh == null || token == null || address == null || !mayMail) {
      throw MailFailure(MailProblem.signInRefused);
    }
    return (
      address: address,
      name: claims?.text('name') ?? '',
      secret: jsonEncode({'client': grant.clientId, 'refresh': refresh}),
      token: token,
    );
  }

  /// An access token for the account [id], whose stored sign-in is [secret].
  Future<String> accessToken(String id, String secret) async {
    final known = _access[id];
    if (known != null && _now().isBefore(known.until)) return known.token;
    final stored = tryDecodeJsonObject(secret);
    final client = stored?.text('client');
    final refresh = stored?.text('refresh');
    if (client == null || refresh == null) {
      throw MailFailure(MailProblem.signInRefused);
    }
    final answer = await _ask({
      'grant_type': 'refresh_token',
      'client_id': client,
      'refresh_token': refresh,
    });
    final token =
        answer.text('access_token') ??
        (throw MailFailure(MailProblem.notUnderstood));
    final lasts = Duration(seconds: answer.integer('expires_in') ?? 3600);
    _access[id] = (token: token, until: _now().add(lasts - _spare));
    return token;
  }

  void forget(String id) => _access.remove(id);

  Future<JsonMap> _ask(Map<String, String> fields) async {
    final http.Response response;
    try {
      response = await _http.post(_endpoint, body: fields).timeout(_timeout);
    } on TimeoutException {
      throw MailFailure(MailProblem.noAnswer);
    } on Exception {
      throw MailFailure(MailProblem.unreachable);
    }
    final json = tryDecodeJsonObject(response.body);
    if (response.statusCode == 200 && json != null) return json;
    // The error is one of a few words and holds no secret.
    throw MailFailure(switch (response.statusCode) {
      429 || >= 500 => MailProblem.tryLater,
      _ => MailProblem.signInRefused,
    }, says: json?.str('error'));
  }

  /// The token comes from Google itself over TLS, so its signature says
  /// nothing more.
  static JsonMap? _claimsIn(String? idToken) {
    final parts = idToken?.split('.') ?? const [];
    if (parts.length != 3) return null;
    try {
      final claims = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      return tryDecodeJsonObject(claims);
    } on FormatException {
      return null;
    }
  }
}
