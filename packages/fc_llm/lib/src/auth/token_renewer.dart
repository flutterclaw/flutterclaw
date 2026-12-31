import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../provider/provider.dart';
import '../router/credential_pool.dart';
import 'chatgpt_auth.dart';
import 'opencode_auth.dart';

final Logger _log = Logger('fc.llm.auth');

/// Renews access tokens, one renewal per credential at a time.
///
/// A refresh token can be used once. Two requests that renew together would
/// make the service think it was stolen, and end the sign-in.
final class TokenRenewer {
  TokenRenewer(
    this._auth,
    this._openCode,
    this._pool,
    this._store,
    this._clock,
  );

  /// Tokens this close to their end are renewed before they are used.
  static const Duration _margin = Duration(minutes: 2);

  final ChatGptAuth _auth;
  final OpenCodeAuth _openCode;
  final CredentialPool _pool;
  final CredentialStore _store;
  final Clock _clock;
  final Map<(String, String), Future<Credential>> _running = {};
  final CancelToken _closed = CancelToken();

  bool canRenew(Credential credential) =>
      credential.kind == CredentialKind.oauth &&
      credential.refreshToken != null &&
      (OpenCodeAuth.owns(credential) ||
          ChatGptAuth.clientOf(credential) != null);

  bool isStale(Credential credential) {
    final end = credential.expiresAt;
    return end != null &&
        canRenew(credential) &&
        !end.isAfter(_clock.now().add(_margin));
  }

  /// Returns a working credential in place of [credential]. The renewal goes
  /// on when the request that asked for it is cancelled: its result is needed
  /// either way.
  Future<Credential> renew(ProviderConfig provider, Credential credential) {
    final key = (credential.host, credential.id);
    final running = _running[key];
    if (running != null) return running;
    final work = _renew(provider, credential);
    _running[key] = work;
    work.whenComplete(() => _running.remove(key)).ignore();
    return work;
  }

  Future<Credential> _renew(
    ProviderConfig provider,
    Credential credential,
  ) async {
    // Another request, or another process, may have been faster.
    for (final current in await _pool.usable(provider)) {
      if (current.id == credential.id && current.secret != credential.secret) {
        if (!isStale(current)) return current;
      }
    }
    final renewed = OpenCodeAuth.owns(credential)
        ? await _openCode.renew(credential, _closed)
        : await _auth.renew(credential, _closed);
    _pool.rememberRenewed(renewed);
    try {
      await _store.save(renewed);
    } on Exception catch (error) {
      // The token still works until the app restarts; failing the request
      // would not bring it back.
      _log.severe('A renewed token was not saved', redactSecrets('$error'));
    }
    return renewed;
  }

  void close() {
    if (!_closed.isCancelled) _closed.cancel('closed');
  }
}
