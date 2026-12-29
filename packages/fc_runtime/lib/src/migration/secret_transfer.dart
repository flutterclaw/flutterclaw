import 'package:fc_core/fc_core.dart';

import '../api/host.dart';
import 'migration_failure.dart';
import 'migration_journal.dart';
import 'migration_report.dart';

/// Moves secrets from the keychain entries of version 1 to those of version 2.
///
/// They are collected first and stored at the very end, right before the new
/// data directory gets its name.
final class SecretTransfer {
  SecretTransfer(this._read, this._journal);

  final Future<String?> Function(String key) _read;
  final MigrationJournal _journal;
  final Map<String, String> _collected = {};

  /// What [keep] was given, by its new name.
  Map<String, String> get collected => Map.unmodifiable(_collected);

  /// How version 1 pointed from its settings to the keychain.
  static final RegExp _reference = RegExp(r'^\s*\{\s*"\$ref"');
  static final RegExp _named = RegExp(
    r'^\s*\{\s*"\$ref"\s*:\s*"secrets/([^"]+)"',
  );

  /// The secret behind [value], which is a reference or, in old settings, the
  /// secret itself. Null when there is none, with a notice about [kind] and
  /// [name] when there should be one. [olderKey] is looked at last.
  Future<String?> resolve(
    String? value, {
    required String kind,
    required String name,
    String? olderKey,
  }) async {
    if (value == null || value.trim().isEmpty) return null;
    if (!_reference.hasMatch(value)) return value.trim();
    final reference = _named.firstMatch(value)?[1];
    final secret =
        (reference == null ? null : await read('secret_$reference')) ??
        (olderKey == null ? null : await read(olderKey));
    if (secret == null) {
      _journal.note(MigrationNoticeKind.secretMissing, {
        'kind': kind,
        'name': name,
      });
    }
    return secret;
  }

  /// The keychain entry [key] of version 1, or null when it is empty.
  Future<String?> read(String key) async {
    try {
      final secret = (await _read(key))?.trim() ?? '';
      return secret.isEmpty ? null : secret;
    } on Object catch (_, stack) {
      // The error itself could quote the entry.
      Error.throwWithStackTrace(
        const MigrationPostponed(MigrationObstacle.keychainUnavailable),
        stack,
      );
    }
  }

  /// Stores [secret] under the new [name] when everything else is done.
  void keep(String name, String secret) => _collected[name] = secret;

  Future<void> storeIn(SecretStore secrets) async {
    try {
      for (final MapEntry(:key, :value) in _collected.entries) {
        await secrets.write(key, value);
      }
    } on Object catch (_, stack) {
      Error.throwWithStackTrace(
        const MigrationPostponed(MigrationObstacle.keychainUnavailable),
        stack,
      );
    }
  }

  /// Whether [text] has something in it that must not be in the settings.
  static bool isIn(String text) => redactSecrets(text) != text;
}
