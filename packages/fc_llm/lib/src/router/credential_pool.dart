import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../error/error_classifier.dart';
import '../model/error.dart';
import '../provider/backend.dart';
import '../provider/provider.dart';

/// What the pool offers for the next attempt.
sealed class CredentialChoice {
  const CredentialChoice();
}

/// Send the request with this credential; null for servers that need none.
final class UseCredential extends CredentialChoice {
  const UseCredential(this.credential, {required this.isLast});

  final Credential? credential;

  /// No other credential is ready to take over.
  final bool isLast;
}

/// Every credential failed lately. [credential] is the one that is ready
/// first, or null if this request has tried them all.
final class AllResting extends CredentialChoice {
  const AllResting(this.credential, this.error);

  final Credential? credential;
  final LlmException error;
}

final class NoCredential extends CredentialChoice {
  const NoCredential();
}

/// Remembers which credentials work.
///
/// Credentials are tried in the order the user gave them, so the same account
/// keeps answering and its prompt cache stays warm. Health is kept per
/// provider and host, and never by position in the list.
final class CredentialPool {
  CredentialPool(this._store, this._clock);

  static const Duration _authRest = Duration(minutes: 5);
  static const Duration _limitRest = Duration(minutes: 1);
  static const Duration _billingRest = Duration(minutes: 60);

  /// A lone credential rests shortly: there is nothing to switch to, and the
  /// user may have fixed the account in the meantime.
  static const Duration _loneRest = Duration(seconds: 60);

  final CredentialStore _store;
  final Clock _clock;
  final Map<_Key, _Health> _health = {};
  final Map<_Key, Credential> _renewed = {};
  final Map<String, LlmProblem> _problems = {};

  /// Credentials that may be sent to [provider], in order. One that belongs to
  /// another host is never among them, whatever the store returns.
  Future<List<Credential>> usable(ProviderConfig provider) async => [
    for (final stored in await _store.credentialsFor(provider))
      if (stored.providerId == provider.id && stored.host == provider.host)
        _newest(stored),
  ];

  /// A renewed token wins over the stored one until the store has it, so a
  /// failed write does not bring back a refresh token that was already used.
  Credential _newest(Credential stored) {
    final renewed = _renewed[_Key.of(stored)];
    if (renewed == null) return stored;
    final storedAt = stored.expiresAt;
    final renewedAt = renewed.expiresAt;
    if (storedAt != null &&
        (renewedAt == null || !storedAt.isBefore(renewedAt))) {
      _renewed.remove(_Key.of(stored));
      return stored;
    }
    return renewed;
  }

  void rememberRenewed(Credential credential) =>
      _renewed[_Key.of(credential)] = credential;

  /// Picks the first healthy credential that is not in [exclude].
  Future<CredentialChoice> pick(
    ProviderConfig provider, {
    required bool needsNone,
    Set<String> exclude = const {},
  }) async {
    final all = await usable(provider);
    if (all.isEmpty) {
      return needsNone
          ? const UseCredential(null, isLast: true)
          : const NoCredential();
    }
    final now = _clock.now();
    final ready = <Credential>[];
    (_Health, Credential)? soonest;
    LlmException? lastError;
    for (final credential in all) {
      final health = _currentHealth(credential);
      final isResting = health != null && health.until.isAfter(now);
      if (isResting) lastError ??= health.error;
      if (exclude.contains(credential.id)) continue;
      if (!isResting) {
        ready.add(credential);
      } else if (soonest == null || health.until.isBefore(soonest.$1.until)) {
        soonest = (health, credential);
      }
    }
    if (ready.isNotEmpty) {
      return UseCredential(ready.first, isLast: ready.length == 1);
    }
    final error = soonest?.$1.error ?? lastError;
    return error == null
        ? const NoCredential()
        : AllResting(soonest?.$2, error);
  }

  /// The health of [credential], unless its secret has changed since.
  _Health? _currentHealth(Credential credential) {
    final key = _Key.of(credential);
    final health = _health[key];
    if (health == null) return null;
    if (health.fingerprint == _fingerprint(credential)) return health;
    _health.remove(key);
    return null;
  }

  /// Not [isPaid] is a request that would have worked without credit too.
  void succeeded(
    ProviderConfig provider,
    Credential? credential, {
    bool isPaid = true,
  }) {
    final problem = _problems[provider.id];
    if (!isPaid && problem != null && !problem.needsSignIn) return;
    if (credential != null) _health.remove(_Key.of(credential));
    if (problem != null &&
        (problem.credentialId == null ||
            problem.credentialId == credential?.id)) {
      _problems.remove(provider.id);
    }
  }

  /// Lets [credential] rest after [error] and records what only the user can
  /// fix.
  Future<void> failed(
    ProviderConfig provider,
    Credential? credential,
    LlmException error,
  ) async {
    final now = _clock.now();
    DateTime? until;
    if (credential != null) {
      final isLone = (await usable(provider)).length < 2;
      final stated = error.retryAfter;
      final rest =
          stated ??
          switch (error.failure) {
            _ when isLone => _loneRest,
            LlmFailure.auth ||
            LlmFailure.authPermanent ||
            LlmFailure.keyRestricted => _authRest,
            // It can still give a short answer when the others fail.
            LlmFailure.billing when affordableTokens(error) != null =>
              _authRest,
            LlmFailure.billing => _billingRest,
            _ => _limitRest,
          };
      until = now.add(rest);
      _health[_Key.of(credential)] = _Health(
        until,
        error,
        _fingerprint(credential),
      );
    }
    if (!needsUser(error)) return;
    _problems[provider.id] = LlmProblem(
      providerId: provider.id,
      credentialId: credential?.id,
      message: error.message,
      failure: error.failure,
      at: now,
      until: error.failure == LlmFailure.billing ? until : null,
    );
  }

  /// Whether only the user can fix [error].
  static bool needsUser(LlmException error) => switch (error.failure) {
    LlmFailure.auth ||
    LlmFailure.authPermanent ||
    LlmFailure.keyRestricted ||
    LlmFailure.billing ||
    LlmFailure.notConfigured => true,
    _ => false,
  };

  LlmProblem? problemOf(String providerId) => _problems[providerId];

  Map<String, CredentialRest> restsOf(String providerId) {
    final now = _clock.now();
    return {
      for (final MapEntry(:key, value: health) in _health.entries)
        if (key.providerId == providerId && health.until.isAfter(now))
          key.id: (until: health.until, failure: health.error.failure),
    };
  }

  void reset(String providerId) {
    _health.removeWhere((key, _) => key.providerId == providerId);
    _problems.remove(providerId);
  }
}

/// Kept instead of the secret itself.
String _fingerprint(Credential credential) =>
    '${sha256.convert(credential.secret.codeUnits)}';

@immutable
final class _Key {
  _Key.of(Credential credential)
    : providerId = credential.providerId,
      host = credential.host,
      id = credential.id;

  final String providerId;
  final String host;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      other.providerId == providerId &&
      other.host == host &&
      other.id == id;

  @override
  int get hashCode => Object.hash(providerId, host, id);
}

@immutable
final class _Health {
  const _Health(this.until, this.error, this.fingerprint);

  final DateTime until;
  final LlmException error;
  final String fingerprint;
}
