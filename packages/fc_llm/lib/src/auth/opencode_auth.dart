import 'package:fc_core/fc_core.dart';

import '../model/error.dart';
import '../provider/provider.dart';
import 'oauth_client.dart';

/// Signs in at the console of OpenCode with a device code: the user approves in
/// a browser, and the app asks until that happened.
final class OpenCodeAuth {
  const OpenCodeAuth(this._oauth, this._clock, {required this.origin});

  static const String _client = 'flutterclaw';
  static const String _idStart = 'opencode-';

  static const Set<LlmFailure> _passes = {
    LlmFailure.network,
    LlmFailure.timeout,
    LlmFailure.serverError,
    LlmFailure.overloaded,
    LlmFailure.rateLimit,
    LlmFailure.upstreamRateLimit,
  };

  final OAuthClient _oauth;
  final Clock _clock;

  /// Such as `https://opencode.ai`.
  final String origin;

  static bool owns(Credential credential) =>
      credential.id.startsWith(_idStart) &&
      credential.kind == CredentialKind.oauth;

  Future<({Uri page, String code, String device, Duration interval})> start(
    CancelToken cancel,
  ) async {
    final json = await _oauth.postJson(
      Uri.parse('$origin/console/auth/device/code'),
      {'client_id': _client, 'supports_org_scope': true},
      cancel,
    );
    final device = json.text('device_code');
    final code = json.text('user_code');
    final page =
        json.text('verification_uri_complete') ?? json.text('verification_uri');
    if (device == null || code == null || page == null) throw _unreadable;
    return (
      // Sent without the host.
      page: Uri.parse(origin).resolve(page),
      code: code,
      device: device,
      interval: Duration(seconds: json.integer('interval') ?? 5),
    );
  }

  /// Asks every [interval] until the user decided.
  Future<Credential> approval(
    ProviderConfig provider,
    String device,
    Duration interval,
    CancelToken cancel,
  ) async {
    var pause = interval;
    while (true) {
      await cancel.race(Future<void>.delayed(pause));
      final JsonMap json;
      try {
        json = await _oauth.postJson(_token, {
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          'device_code': device,
          'client_id': _client,
        }, cancel);
      } on LlmException catch (error) {
        switch (error.code) {
          case 'authorization_pending':
            continue;
          case 'slow_down':
            pause += const Duration(seconds: 5);
            continue;
          case 'access_denied':
            throw const LlmException(
              LlmFailure.cancelled,
              'The sign-in was declined.',
            );
          case 'expired_token':
            throw const LlmException(
              LlmFailure.cancelled,
              'The sign-in took too long.',
            );
          default:
            // The network can be gone for a moment, above all while the
            // browser is in front. The user may have approved already.
            if (!_passes.contains(error.failure)) rethrow;
            continue;
        }
      }
      return _credential(
        json,
        id: '$_idStart${randomHex(6)}',
        providerId: provider.id,
        host: provider.host,
      );
    }
  }

  /// The refresh token works once, so the result must be saved.
  Future<Credential> renew(Credential credential, CancelToken cancel) async {
    final json = await _oauth.postJson(_token, {
      'grant_type': 'refresh_token',
      'refresh_token': credential.refreshToken ?? '',
      'client_id': _client,
    }, cancel);
    return _credential(
      json,
      id: credential.id,
      providerId: credential.providerId,
      host: credential.host,
      organization: credential.accountId,
    );
  }

  Uri get _token => Uri.parse('$origin/console/auth/device/token');

  Credential _credential(
    JsonMap json, {
    required String id,
    required String providerId,
    required String host,
    String? organization,
  }) => Credential(
    id: id,
    providerId: providerId,
    host: host,
    kind: CredentialKind.oauth,
    secret: json.text('access_token') ?? (throw _unreadable),
    refreshToken: json.text('refresh_token') ?? (throw _unreadable),
    expiresAt: _clock.now().add(
      Duration(seconds: json.integer('expires_in') ?? 3600),
    ),
    accountId: json.text('org_id') ?? organization,
    label: 'OpenCode',
  );

  static const LlmException _unreadable = LlmException(
    LlmFailure.auth,
    'The sign-in failed. OpenCode sent an answer that could not be read.',
  );
}
