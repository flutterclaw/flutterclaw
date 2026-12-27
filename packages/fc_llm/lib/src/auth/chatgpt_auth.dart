import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../model/error.dart';
import '../provider/provider.dart';
import 'jwt.dart';
import 'oauth_client.dart';
import 'pkce.dart';

/// "Sign in with ChatGPT" for apps that run on the user's own device.
///
/// The first sign-in registers a client for this installation; OpenAI returns
/// its id. Access tokens name that client, so renewing needs nothing else.
final class ChatGptAuth {
  ChatGptAuth(this._oauth, this._clock, {required this.issuer});

  /// Entry point for registration. Never used to exchange or renew tokens.
  static const String _newClient = 'dynamic_agent_client';
  static const String _planScope = 'chatgpt.tokens.use.direct';
  static const String _scope =
      'openid profile email offline_access resource.invoke $_planScope';
  static const String callbackPath = '/auth/callback';

  /// What the tokens are good for. OpenAI knows no other value, whatever the
  /// base URL of the provider looks like.
  static const String _resource = 'https://api.openai.com/v1';
  static final RegExp _issuedClient = RegExp(r'^oaiapp_[A-Za-z0-9_-]+$');

  final OAuthClient _oauth;
  final Clock _clock;
  final String issuer;

  Uri get _tokenEndpoint => Uri.parse('$issuer/api/accounts/oauth/token');

  Uri authorizeUrl({
    required String redirectUri,
    required String hostId,
    required String state,
    required String nonce,
    required Pkce pkce,
    String? clientId,
  }) => Uri.parse('$issuer/api/accounts/authorize').replace(
    queryParameters: {
      'response_type': 'code',
      'client_id': clientId ?? _newClient,
      if (clientId == null) 'agent_name_hint': 'FlutterClaw',
      'ext_agent_host_id': hostId,
      'redirect_uri': redirectUri,
      'resource': _resource,
      'scope': _scope,
      'code_challenge': pkce.challenge,
      'code_challenge_method': 'S256',
      'state': state,
      'nonce': nonce,
    },
  );

  /// The id OpenAI issued for the client that got [credential]. Null for the
  /// tokens of every other service, which must not be sent to OpenAI.
  static String? clientOf(Credential credential) {
    final id = jwtClaims(credential.secret)?.str('client_id');
    return id != null && _issuedClient.hasMatch(id) ? id : null;
  }

  /// Exchanges the code in [redirect] and checks who signed in.
  Future<Credential> exchange({
    required ProviderConfig provider,
    required Uri redirect,
    required String redirectUri,
    required String state,
    required String nonce,
    required Pkce pkce,
    required CancelToken cancel,
    Credential? previous,
  }) async {
    final answer = redirect.queryParameters;
    _checkAnswer(answer, state);
    final known = previous == null ? null : clientOf(previous);
    final issued = answer['client_id'];
    final clientId = issued ?? known;
    if (clientId == null ||
        !_issuedClient.hasMatch(clientId) ||
        known != null && clientId != known) {
      throw _invalid('OpenAI did not register this device.');
    }
    final json = await _oauth.postForm(_tokenEndpoint, {
      'grant_type': 'authorization_code',
      'client_id': clientId,
      'code': answer['code']!,
      'code_verifier': pkce.verifier,
      'redirect_uri': redirectUri,
      'resource': _resource,
    }, cancel);
    final idToken = json.text('id_token');
    if (idToken == null) throw _invalid('The answer has no identity.');
    final claims = await _verifiedClaims(idToken, clientId, nonce, cancel);
    final scopes = (json.text('scope') ?? '').split(' ');
    if (!scopes.contains(_planScope)) {
      throw const LlmException(
        LlmFailure.authPermanent,
        'The use of your ChatGPT plan was not allowed. '
        'Sign in again and allow it, or use an API key.',
        code: 'plan_not_shared',
      );
    }
    final account =
        '${sha256.convert('$issuer $clientId ${claims.str('sub')}'.codeUnits)}'
            .substring(0, 24);
    if (previous?.accountId != null && previous!.accountId != account) {
      throw _invalid('Another ChatGPT account signed in.');
    }
    return Credential(
      id: previous?.id ?? 'chatgpt-$account',
      providerId: provider.id,
      host: provider.host,
      kind: CredentialKind.oauth,
      secret: json.text('access_token') ?? (throw _invalid('No token came.')),
      refreshToken: json.text('refresh_token'),
      expiresAt: _expiry(json),
      accountId: account,
      label: claims.text('email') ?? 'ChatGPT',
    );
  }

  Future<JsonMap> _verifiedClaims(
    String idToken,
    String clientId,
    String nonce,
    CancelToken cancel,
  ) async {
    final jwks = await _oauth.getJson(
      Uri.parse('$issuer/.well-known/jwks.json'),
      cancel,
    );
    final claims = jwtClaims(idToken);
    final now = _clock.now().epochSeconds;
    final isValid =
        claims != null &&
        hasValidRs256Signature(idToken, jwks.objects('keys')) &&
        claims.str('iss') == issuer &&
        (claims['aud'] == clientId ||
            claims.strings('aud').contains(clientId)) &&
        (claims['azp'] == null || claims['azp'] == clientId) &&
        claims.str('nonce') == nonce &&
        claims.text('sub') != null &&
        // Clocks of phones are not exact.
        (claims.number('exp') ?? 0) > now - 300;
    if (!isValid) throw _invalid('The identity could not be verified.');
    return claims;
  }

  /// Gets a new access token. The refresh token changes with every call, so
  /// the caller must not run two at once and must save the result.
  Future<Credential> renew(Credential credential, CancelToken cancel) async {
    final clientId = clientOf(credential);
    final refreshToken = credential.refreshToken;
    if (clientId == null || refreshToken == null) {
      throw const LlmException(
        LlmFailure.authPermanent,
        'The sign-in cannot be renewed. Sign in again.',
      );
    }
    final json = await _oauth.postForm(_tokenEndpoint, {
      'grant_type': 'refresh_token',
      'client_id': clientId,
      'refresh_token': refreshToken,
      'resource': _resource,
    }, cancel);
    final token = json.text('access_token');
    if (token == null) throw _invalid('No token came.');
    return Credential(
      id: credential.id,
      providerId: credential.providerId,
      host: credential.host,
      kind: credential.kind,
      secret: token,
      refreshToken: json.text('refresh_token') ?? refreshToken,
      expiresAt: _expiry(json),
      accountId: credential.accountId,
      label: credential.label,
    );
  }

  DateTime _expiry(JsonMap json) =>
      // Sent as a number or as text.
      _clock.now().add(Duration(seconds: json.integer('expires_in') ?? 3600));
}

/// Checks what the browser came back with, before any of it is used.
void _checkAnswer(Map<String, String> answer, String state) {
  if (!constantTimeEquals(answer['state'] ?? '', state)) {
    throw _invalid('The answer does not belong to this sign-in.');
  }
  final error = answer['error'];
  if (error != null) {
    throw LlmException(
      error == 'access_denied' ? LlmFailure.cancelled : LlmFailure.auth,
      error == 'access_denied'
          ? 'The sign-in was declined.'
          : 'The sign-in failed.',
      code: redactSecrets(error),
    );
  }
  if ((answer['code'] ?? '').isEmpty) {
    throw _invalid('The answer has no code.');
  }
}

LlmException _invalid(String reason) =>
    LlmException(LlmFailure.auth, 'The sign-in failed. $reason');
