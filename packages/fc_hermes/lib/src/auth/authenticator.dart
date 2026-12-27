import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../connection/failure.dart';
import '../http/transport.dart';
import 'credentials.dart';
import 'server_probe.dart';

/// Keeps one sign-in usable: hands out valid credentials, renews them in time
/// and ends them.
///
/// There must be one instance per server in the whole app. The server accepts
/// a renewal token once, so two instances that renew at the same time would
/// sign the user out.
final class HermesAuthenticator {
  HermesAuthenticator({
    required this._transport,
    required this._store,
    this._clock = const SystemClock(),
    Logger? logger,
  }) : _log = logger ?? Logger('fc.hermes.auth');

  static const Duration renewBefore = Duration(seconds: 60);

  final HermesTransport _transport;
  final CredentialStore _store;
  final Clock _clock;
  final Logger _log;
  HermesCredentials? _credentials;
  bool _loaded = false;
  Future<HermesCredentials?>? _loading;
  Future<SignInCredentials>? _renewal;

  /// Seemed expired the moment they were issued, so the clock of this phone is
  /// wrong. They are used until the server refuses them; otherwise every
  /// request would renew them.
  SignInCredentials? _ageless;

  /// Changes one at a time, so that a slow keychain cannot bring back a
  /// sign-in that has ended in the meantime.
  final Mutex _changing = Mutex();
  final StreamController<bool> _changes = StreamController.broadcast();

  /// True after signing in, false after a sign-out or when the server has
  /// ended the sign-in.
  Stream<bool> get signedInChanges => _changes.stream;

  /// The stored credentials, without checking them.
  Future<HermesCredentials?> get credentials async {
    if (_loaded) return _credentials;
    // Read once: renewing depends on everybody holding the same instance.
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<HermesCredentials?> _load() async {
    final stored = await _store.read();
    // Signed in while the keychain was answering: that is newer.
    if (!_loaded) {
      _credentials = stored;
      _loaded = true;
    }
    return _credentials;
  }

  /// Replaces the credentials after a sign-in.
  Future<void> accept(HermesCredentials credentials) async {
    await _changing.run(() => _keep(credentials));
    _announce(isSignedIn: true);
  }

  /// Credentials that are valid now, renewed if necessary.
  ///
  /// Throws a [HermesFailure]: `signInNeeded` if the user has to act, another
  /// kind if the server could not be asked.
  Future<HermesCredentials> valid() async {
    final current = await credentials;
    switch (current) {
      case null:
        throw const HermesFailure(HermesFailureKind.signInNeeded);
      case AccessKeyCredentials():
        return current;
      case SignInCredentials(:final expiresAt):
        final left = expiresAt.difference(_clock.now());
        if (left > renewBefore || identical(current, _ageless)) return current;
        try {
          return await renew(current);
        } on HermesFailure catch (failure) {
          // Still good for a moment. Better than failing for a server that
          // cannot renew right now.
          if (failure.kind == HermesFailureKind.signInNeeded ||
              left <= Duration.zero) {
            rethrow;
          }
          return current;
        }
    }
  }

  /// Renews after the server refused [refused], unless somebody else has done
  /// so meanwhile. All callers at one moment share one renewal.
  Future<HermesCredentials> renew(SignInCredentials refused) async {
    final running = _renewal;
    if (running != null) return running;
    final current = await credentials;
    if (current is! SignInCredentials) {
      throw const HermesFailure(HermesFailureKind.signInNeeded);
    }
    if (current.accessToken != refused.accessToken) return current;
    final renewal = _renewal ??= _renew(current)
        .whenComplete(() => _renewal = null);
    return renewal;
  }

  Future<SignInCredentials> _renew(SignInCredentials current) async {
    final token = current.refreshToken;
    if (token == null) {
      await _forget(current);
      throw const HermesFailure(HermesFailureKind.signInNeeded);
    }
    final reply = await _transport.send(
      HttpCall.json(
        'POST',
        '/auth/native/refresh',
        body: {'refresh_token': token, 'provider': current.provider},
      ),
      timeout: const Duration(seconds: 10),
    );
    final json = reply.jsonObject;
    // Only Hermes itself can end a sign-in, not a proxy on the way.
    if (reply.status == 401 && json != null) {
      await _forget(current);
      throw HermesFailure(HermesFailureKind.signInNeeded, status: reply.status);
    }
    if (!reply.isOk || json == null) {
      throw HermesServerProbe.failureOf(reply) ??
          HermesFailure(
            HermesFailureKind.serverBusy,
            status: reply.status,
            detail: 'The sign-in could not be renewed',
          );
    }
    final SignInCredentials renewed;
    try {
      renewed = SignInCredentials.fromAnswer(
        json,
        loginId: reply.headers['x-hermes-login-id'],
        previous: current,
      );
    } on JsonShapeError catch (error) {
      throw HermesFailure(
        HermesFailureKind.protocolError,
        detail: error.message,
      );
    }
    if (renewed.expiresAt.difference(_clock.now()) <= renewBefore) {
      _log.warning('The sign-in expires at once. Is the clock right?');
      _ageless = renewed;
    }
    return _changing.run(() => _keepRenewed(current, renewed));
  }

  Future<SignInCredentials> _keepRenewed(
    SignInCredentials previous,
    SignInCredentials renewed,
  ) async {
    final current = _credentials;
    if (!identical(current, previous)) {
      // Signed out, or in again, while the server was answering.
      if (current is SignInCredentials) return current;
      throw const HermesFailure(HermesFailureKind.signInNeeded);
    }
    try {
      // Stored before anybody uses it: the old token is already worthless.
      await _keep(renewed);
    } on Exception catch (_, stack) {
      // Usable until the app ends, which is better than signing out now.
      _log.severe('The renewed sign-in could not be stored', null, stack);
      _credentials = renewed;
    }
    return renewed;
  }

  /// Ends the sign-in on the server and forgets it here, even if the server
  /// cannot be reached.
  Future<void> signOut() async {
    final current = await _changing.run(() async {
      final ended = await credentials;
      await _keep(null);
      return ended;
    });
    if (current != null) _announce(isSignedIn: false);
    if (current is! SignInCredentials) return;
    try {
      await _transport.send(
        HttpCall.json(
          'POST',
          '/auth/native/logout',
          body: {
            'login_id': ?current.loginId,
            'token': ?current.refreshToken,
            'access_token': current.accessToken,
          },
        ),
        timeout: const Duration(seconds: 5),
      );
    } on HermesFailure catch (failure) {
      _log.info('Signed out here, but the server was not told: $failure');
    }
  }

  /// The server ended the sign-in [ended]. A newer one stays.
  Future<void> _forget(SignInCredentials ended) async {
    final isForgotten = await _changing.run(() async {
      if (!identical(_credentials, ended)) return false;
      try {
        await _keep(null);
      } on Exception catch (_, stack) {
        // What is left in the store is refused once more after a restart.
        _log.severe('The ended sign-in could not be removed', null, stack);
        _credentials = null;
      }
      return true;
    });
    if (isForgotten) _announce(isSignedIn: false);
  }

  Future<void> _keep(HermesCredentials? credentials) async {
    await _store.write(credentials);
    _credentials = credentials;
    _loaded = true;
  }

  void _announce({required bool isSignedIn}) {
    if (!_changes.isClosed) _changes.add(isSignedIn);
  }

  Future<void> close() => _changes.close();
}
