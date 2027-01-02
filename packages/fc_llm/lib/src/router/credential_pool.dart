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
/// provider and host, and never by position in the list. A limit that counts for
/// one model is kept for that model, so the others of the account still answer.
final class CredentialPool {
  CredentialPool(this._store, this._clock);

  static const Duration _authRest = Duration(minutes: 5);
  static const Duration _limitRest = Duration(minutes: 1);
  static const Duration _billingRest = Duration(minutes: 60);

  /// A lone credential rests shortly: there is nothing to switch to, and the
  /// user may have fixed the account in the meantime.
  static const Duration _loneRest = Duration(seconds: 60);

  /// A limit that nobody explains is one of the model as long as it ends this
  /// soon: requests and tokens of a minute are counted for each model. What takes
  /// hours is the allowance of a plan more often than not.
  static const Duration _longestOfModel = Duration(hours: 1);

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

  /// Picks the first credential that can ask [model] and is not in [exclude].
  Future<CredentialChoice> pick(
    ProviderConfig provider, {
    required String model,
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
      final health = _restOf(credential, model, now);
      if (health != null) lastError ??= health.errorAt(now);
      if (exclude.contains(credential.id)) continue;
      if (health == null) {
        ready.add(credential);
      } else if (soonest == null || health.until.isBefore(soonest.$1.until)) {
        soonest = (health, credential);
      }
    }
    if (ready.isNotEmpty) {
      return UseCredential(ready.first, isLast: ready.length == 1);
    }
    final error = soonest?.$1.errorAt(now) ?? lastError;
    return error == null
        ? const NoCredential()
        : AllResting(soonest?.$2, error);
  }

  /// What keeps [credential] from asking [model], whichever lasts longer. Null
  /// when nothing does.
  _Health? _restOf(Credential credential, String model, DateTime now) {
    _Health? longest;
    for (final key in [_Key.of(credential), _Key.of(credential, model)]) {
      final health = _health[key];
      if (health == null) continue;
      if (health.fingerprint != _fingerprint(credential)) {
        _health.remove(key);
      } else if (health.until.isAfter(longest?.until ?? now)) {
        longest = health;
      }
    }
    return longest;
  }

  /// [model] has answered with [credential]. Without one, somebody has asked
  /// whether the account works, and then nothing of it rests any longer.
  ///
  /// Not [isPaid] is a request that would have worked without credit too.
  void succeeded(
    ProviderConfig provider,
    Credential? credential, {
    String? model,
    bool isPaid = true,
  }) {
    final problem = _problems[provider.id];
    if (!isPaid && problem != null && !problem.needsSignIn) return;
    if (credential != null) {
      final whole = _Key.of(credential);
      _health.removeWhere(
        (key, _) =>
            key.whole == whole &&
            (model == null || key.model == null || key.model == model),
      );
    }
    if (problem != null &&
        (problem.credentialId == null ||
            problem.credentialId == credential?.id)) {
      _problems.remove(provider.id);
    }
  }

  /// Lets [credential] rest after [error], or only its use for [model], and
  /// records what only the user can fix.
  Future<void> failed(
    ProviderConfig provider,
    Credential? credential,
    LlmException error, {
    String? model,
  }) async {
    final now = _clock.now();
    DateTime? until;
    if (credential != null) {
      final isLone = (await usable(provider)).length < 2;
      final stated = error.retryAfter;
      final rest =
          // Somebody may add credit or raise the limit long before its end.
          (error.failure == LlmFailure.billing &&
                  stated != null &&
                  stated > _billingRest
              ? _billingRest
              : stated) ??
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
      _health[_Key.of(credential, _isOfModel(error) ? model : null)] = _Health(
        at: now,
        until: until,
        error: error,
        fingerprint: _fingerprint(credential),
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

  static bool _isOfModel(LlmException error) =>
      error.failure == LlmFailure.rateLimit &&
      switch (error.limitScope) {
        LimitScope.model => true,
        LimitScope.account => false,
        null => (error.retryAfter ?? Duration.zero) <= _longestOfModel,
      };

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

  /// Without what counts for one model only: the credential is good for others.
  Map<String, CredentialRest> restsOf(String providerId) {
    final now = _clock.now();
    return {
      for (final MapEntry(:key, value: health) in _health.entries)
        if (key.providerId == providerId &&
            key.model == null &&
            health.until.isAfter(now))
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

/// A credential, or its use for one [model].
@immutable
final class _Key {
  _Key.of(Credential credential, [String? model])
    : this._(credential.providerId, credential.host, credential.id, model);

  const _Key._(this.providerId, this.host, this.id, this.model);

  final String providerId;
  final String host;
  final String id;
  final String? model;

  _Key get whole => _Key._(providerId, host, id, null);

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      other.providerId == providerId &&
      other.host == host &&
      other.id == id &&
      other.model == model;

  @override
  int get hashCode => Object.hash(providerId, host, id, model);
}

@immutable
final class _Health {
  const _Health({
    required this.at,
    required this.until,
    required this.error,
    required this.fingerprint,
  });

  final DateTime at;
  final DateTime until;
  final LlmException error;
  final String fingerprint;

  /// The failure as the provider would tell it [now]: part of the wait is over.
  LlmException errorAt(DateTime now) => switch (error.retryAfter) {
    final wait? => error.copyWith(retryAfter: wait - now.difference(at)),
    null => error,
  };
}
