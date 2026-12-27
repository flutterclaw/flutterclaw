import 'dart:async';
import 'dart:convert';

import 'package:fc_client/fc_client.dart' show KeyStore;
import 'package:fc_core/fc_core.dart' show Mutex;
import 'package:fc_runtime/fc_runtime.dart' show SecretStore;
import 'package:logging/logging.dart';

import 'secret_vault.dart';

final Logger _log = Logger('host.secrets');

/// The secrets cannot be used now. It says nothing about whether they exist.
final class SecretsUnavailable implements Exception {
  const SecretsUnavailable(this.detail);

  final String detail;

  @override
  String toString() => 'SecretsUnavailable: $detail';
}

/// The Keychain or the Keystore, for the agents of this phone and for the
/// sign-ins on other machines. There is one for the whole app, because it does
/// one thing after the other: a write that is tried again must not replace a
/// later one.
///
/// Names are used as they are. Version 1 of the app stored its secrets the same
/// way, so they are found under their old names.
final class PhoneSecrets implements SecretStore, KeyStore {
  PhoneSecrets(this._vault, {this._pause = Future<void>.delayed});

  static const int maxNameLength = 512;

  /// Android keeps all values in one file, which it reads as a whole.
  static const int maxValueBytes = 256 << 10;

  /// The Keystore of some phones fails now and then, mostly right after the
  /// start, and works a moment later.
  static const List<Duration> _pauses = [
    Duration(milliseconds: 100),
    Duration(milliseconds: 400),
  ];

  /// A Keystore that does not answer at all must not keep the agents from
  /// starting, or hold up everybody else who needs a secret.
  static const Duration limit = Duration(seconds: 15);

  final SecretVault _vault;
  final Future<void> Function(Duration duration) _pause;
  final Mutex _oneByOne = Mutex();
  bool _hasWarned = false;

  /// Null also for a value that can never be read again, because whoever needs
  /// it can only ask for it anew. Throws [SecretsUnavailable] when it may be
  /// there and cannot be read now.
  @override
  Future<String?> read(String name) {
    _checkName(name);
    return _oneByOne.run(() async {
      try {
        return await _persistently(() => _vault.read(name));
      } on VaultException catch (error) {
        if (error.fault == VaultFault.unavailable) throw _unavailable(error);
        _warnOnce(error);
        return null;
      }
    });
  }

  @override
  Future<void> write(String name, String value) {
    _checkName(name);
    if (utf8.encode(value).length > maxValueBytes) {
      throw ArgumentError('The value of a secret is too long');
    }
    return _change(
      ({required startsOver}) =>
          _vault.write(name, value, startsOver: startsOver),
    );
  }

  @override
  Future<void> delete(String name) {
    _checkName(name);
    return _change(
      ({required startsOver}) => _vault.delete(name, startsOver: startsOver),
    );
  }

  /// A vault nobody can read any more is emptied, or no account could ever be
  /// signed in again.
  Future<void> _change(
    Future<void> Function({required bool startsOver}) change,
  ) => _oneByOne.run(() async {
    try {
      await _persistently(() => change(startsOver: false));
    } on VaultException catch (error) {
      if (error.fault == VaultFault.unavailable) throw _unavailable(error);
      _warnOnce(error);
      try {
        await _limited(() => change(startsOver: true));
      } on VaultException catch (error) {
        throw _unavailable(error);
      }
    }
  });

  /// Even what looks lost is tried again before anybody draws conclusions.
  Future<T> _persistently<T>(Future<T> Function() call) async {
    for (final pause in _pauses) {
      try {
        return await _limited(call);
      } on VaultException {
        await _pause(pause);
      }
    }
    return _limited(call);
  }

  Future<T> _limited<T>(Future<T> Function() call) => call().timeout(
    limit,
    onTimeout: () => throw const SecretsUnavailable('No answer'),
  );

  SecretsUnavailable _unavailable(VaultException error) {
    _log.warning('The secrets are not available: $error');
    return SecretsUnavailable(error.detail);
  }

  void _warnOnce(VaultException error) {
    if (_hasWarned) return;
    _hasWarned = true;
    _log.warning(
      'Secrets are damaged, as after restoring a backup. Sign-ins have to be '
      'done again: $error',
    );
  }

  /// The name becomes part of an XML file on Android, which has no way to write
  /// control characters or half of a surrogate pair. One of them would make the
  /// whole file unreadable.
  static void _checkName(String name) {
    final isFine =
        name.isNotEmpty &&
        name.length <= maxNameLength &&
        !name.runes.any(
          (rune) => rune < 0x20 || rune >= 0xD800 && rune < 0xE000,
        );
    if (!isFine) throw ArgumentError('Not a name for a secret');
  }
}
