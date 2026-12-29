import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../../api/catalog.dart' show KeyPlace;
import '../../kernel/kernel.dart';

final Logger _log = Logger('fc.credentials');

/// What may be known about a stored credential without opening the keychain.
@immutable
final class CredentialHint {
  const CredentialHint({
    required this.id,
    required this.host,
    required this.label,
    required this.isSignIn,
    this.keyEnd,
    this.isPaused = false,
  });

  final String id;
  final String host;
  final String label;

  /// Came from a sign-in in the browser, not from a key somebody typed.
  final bool isSignIn;

  /// The last characters of a key. Null for a sign-in, and for a key so short
  /// that they would give it away.
  final String? keyEnd;
  final bool isPaused;
}

/// Credentials of model providers in the keychain, one entry per provider that
/// holds all of its accounts.
///
/// Hints about them are kept in `state.db`, because the keychain answers only
/// asynchronously and may ask the user. They are corrected whenever the
/// keychain is read.
final class CredentialVault {
  CredentialVault(this._kernel);

  final Kernel _kernel;
  final Map<String, Mutex> _locks = {};

  static String _secretName(String providerId) => 'provider.$providerId';
  static String _hintName(String providerId) => 'credentials.$providerId';

  List<CredentialHint> hints(String providerId) {
    final text = _kernel.store.meta.read(_hintName(providerId));
    return [
      for (final json
          in tryDecodeJsonObject(text)?.objects('accounts') ??
              const <JsonMap>[])
        CredentialHint(
          id: json.str('id') ?? '',
          host: json.str('host') ?? '',
          label: json.str('label') ?? '',
          isSignIn: json.flag('sign_in'),
          keyEnd: json.str('key_end'),
          isPaused: json.flag('paused'),
        ),
    ];
  }

  /// Corrects the hints of [providerId]. True when they were wrong.
  Future<bool> refreshHints(String providerId) async {
    final before = _kernel.store.meta.read(_hintName(providerId));
    await read(providerId);
    return before != _kernel.store.meta.read(_hintName(providerId));
  }

  /// Everything stored for [providerId], whatever its host.
  Future<List<Credential>> read(String providerId) =>
      _locked(providerId, () => _read(providerId));

  /// Adds or replaces a credential. A key that is already there keeps its id,
  /// its name and as a reserve also its place, and is in use again.
  ///
  /// When the keychain cannot be read, the error goes to the caller and nothing
  /// is written: the entry may hold accounts that would be lost.
  Future<Credential> save(
    Credential credential, {
    KeyPlace place = KeyPlace.reserve,
  }) => _locked(credential.providerId, () async {
    final all = await _read(credential.providerId);
    final index = all.indexWhere(
      (other) =>
          other.id == credential.id ||
          other.host == credential.host && other.secret == credential.secret,
    );
    final saved = index < 0
        ? credential
        : _copy(
            credential,
            id: all[index].id,
            label: credential.label ?? all[index].label,
          );
    if (index >= 0) all.removeAt(index);
    await _write(credential.providerId, switch (place) {
      KeyPlace.only => [saved],
      KeyPlace.first => [saved, ...all],
      KeyPlace.reserve => all..insert(index < 0 ? all.length : index, saved),
    });
    return saved;
  });

  /// Stores a renewed token in the place of the old one, unless that was removed
  /// or replaced meanwhile.
  Future<void> renew(Credential credential) =>
      _locked(credential.providerId, () async {
        final all = await _read(credential.providerId);
        final index = all.indexWhere((other) => other.id == credential.id);
        if (index < 0) return;
        // The user may have changed these while the token was on its way.
        all[index] = _copy(
          credential,
          label: all[index].label ?? credential.label,
          isPaused: all[index].isPaused,
        );
        await _write(credential.providerId, all);
      });

  /// Changes what the user says about a credential. An empty [label] takes the
  /// name away.
  Future<void> change(
    String providerId,
    String credentialId, {
    String? label,
    bool? isPaused,
  }) => _locked(providerId, () async {
    final all = await _read(providerId);
    final index = all.indexWhere((it) => it.id == credentialId);
    if (index < 0) return;
    final old = all[index];
    all[index] = _copy(
      old,
      label: switch (label) {
        null => old.label,
        '' => null,
        _ => label,
      },
      isPaused: isPaused ?? old.isPaused,
    );
    await _write(providerId, all);
  });

  Future<void> remove(String providerId, String credentialId) =>
      _locked(providerId, () async {
        final all = await _read(providerId);
        final left = [
          for (final credential in all)
            if (credential.id != credentialId) credential,
        ];
        if (left.length != all.length) await _write(providerId, left);
      });

  Future<void> removeAll(String providerId) => _locked(providerId, () async {
    await _kernel.host.secrets.delete(_secretName(providerId));
    _kernel.store.meta.write(_hintName(providerId), null);
  });

  Future<T> _locked<T>(String providerId, Future<T> Function() body) =>
      _locks.putIfAbsent(providerId, Mutex.new).run(body);

  Future<List<Credential>> _read(String providerId) async {
    final text = await _kernel.host.secrets.read(_secretName(providerId));
    final json = tryDecodeJsonObject(text);
    if (text != null && json == null) {
      _log.severe('The stored credentials of $providerId are damaged.');
    }
    final credentials = [
      for (final item in json?.objects('credentials') ?? const <JsonMap>[])
        ?_decode(item, providerId),
    ];
    _saveHints(providerId, credentials);
    return credentials;
  }

  Future<void> _write(String providerId, List<Credential> credentials) async {
    if (credentials.isEmpty) {
      await _kernel.host.secrets.delete(_secretName(providerId));
    } else {
      await _kernel.host.secrets.write(
        _secretName(providerId),
        jsonEncode({
          'credentials': [for (final item in credentials) _encode(item)],
        }),
      );
    }
    _saveHints(providerId, credentials);
  }

  void _saveHints(String providerId, List<Credential> credentials) {
    final text = credentials.isEmpty
        ? null
        : jsonEncode({
            'accounts': [
              for (final credential in credentials)
                withoutNulls({
                  'id': credential.id,
                  'host': credential.host,
                  'label': labelOf(credential),
                  if (_isSignIn(credential))
                    'sign_in': true
                  else
                    'key_end': _endOf(credential),
                  if (credential.isPaused) 'paused': true,
                }),
            ],
          });
    final meta = _kernel.store.meta;
    if (meta.read(_hintName(providerId)) != text) {
      meta.write(_hintName(providerId), text);
    }
  }

  /// Name of the account, or the key with its middle hidden.
  static String labelOf(Credential credential) {
    if (credential.label case final label? when label.isNotEmpty) return label;
    if (credential.kind == CredentialKind.oauth) return 'Signed in';
    final end = _endOf(credential);
    if (end == null) return '••••';
    final prefix =
        RegExp('^[A-Za-z]{2,4}-').stringMatch(credential.secret) ?? '';
    return '$prefix…$end';
  }

  /// OpenRouter hands out a key after a sign-in, next to the id of the account.
  static bool _isSignIn(Credential credential) =>
      credential.kind == CredentialKind.oauth || credential.accountId != null;

  static String? _endOf(Credential credential) {
    // Of AWS keys only the first part, which is an identifier and no secret.
    final key = credential.secret.split(':').first;
    return key.length < 16 ? null : key.substring(key.length - 4);
  }

  static Credential _copy(
    Credential credential, {
    required String? label,
    String? id,
    bool isPaused = false,
  }) => Credential(
    id: id ?? credential.id,
    providerId: credential.providerId,
    host: credential.host,
    kind: credential.kind,
    secret: credential.secret,
    refreshToken: credential.refreshToken,
    expiresAt: credential.expiresAt,
    accountId: credential.accountId,
    label: label,
    isPaused: isPaused,
  );

  static JsonMap _encode(Credential credential) => withoutNulls({
    'id': credential.id,
    'host': credential.host,
    'kind': credential.kind.name,
    'secret': credential.secret,
    'refresh_token': credential.refreshToken,
    'expires_at': credential.expiresAt?.epochSeconds,
    'account_id': credential.accountId,
    'label': credential.label,
    if (credential.isPaused) 'paused': true,
  });

  static Credential? _decode(JsonMap json, String providerId) {
    final id = json.text('id');
    final host = json.text('host');
    final secret = json.text('secret');
    final kind = CredentialKind.values.asNameMap()[json.str('kind')];
    if (id == null || host == null || secret == null || kind == null) {
      return null;
    }
    return Credential(
      id: id,
      providerId: providerId,
      host: host,
      kind: kind,
      secret: secret,
      refreshToken: json.str('refresh_token'),
      expiresAt: switch (json.number('expires_at')) {
        final at? => dateTimeFromEpochSeconds(at),
        null => null,
      },
      accountId: json.str('account_id'),
      label: json.str('label'),
      isPaused: json.flag('paused'),
    );
  }
}
