import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_error.dart';

/// What a key stands for: [nonce] names the work, so that a repeated request
/// finds the session and the prompt the first one made.
/// [sessionId] is the one [Idempotency.bind] recorded for the first request.
typedef IdempotencyClaim = ({String nonce, bool isReplay, String? sessionId});

/// Remembers which `Idempotency-Key` clients sent, on disk, so that a retry
/// does not run a turn twice, not even after the app was closed in between.
final class Idempotency {
  Idempotency(
    this._runtime,
    this._clock, {
    this.retention = const Duration(hours: 24),
    this.maxEntries = 500,
  });

  static const String _prefix = 'api.idem.';

  final ClawRuntime _runtime;
  final Clock _clock;
  final Duration retention;
  final int maxEntries;
  int _written = 0;

  KeyValueStore get _storage => _runtime.storage;

  /// The key a client sent, or null when it sent none.
  static String? keyOf(Map<String, String> headers) {
    final key = headers['idempotency-key'];
    if (key == null) return null;
    final isVisible =
        key.isNotEmpty &&
        key.length <= 255 &&
        key.codeUnits.every((unit) => unit >= 33 && unit <= 126);
    if (!isVisible) {
      throw const ApiError(
        400,
        'Idempotency-Key must be 1-255 visible ASCII characters',
        code: 'invalid_idempotency_key',
      );
    }
    return key;
  }

  /// Records [key] of [by] for [route] before anything is done for it. A key
  /// that was used for another [body] is refused.
  IdempotencyClaim claim(
    Principal by,
    String route,
    String? key,
    Object? body,
  ) {
    if (key == null) {
      return (nonce: newUuidHex(), isReplay: false, sessionId: null);
    }
    final name = _name(by, route, key);
    final fingerprint = _digest(canonicalJson(body));
    final now = _clock.now();
    final known = _read(_storage.read(name));
    if (known != null && now.difference(known.at) < retention) {
      if (known.fingerprint != fingerprint) {
        throw const ApiError(
          409,
          'Idempotency-Key was already used with a different request payload',
          code: 'idempotency_key_conflict',
        );
      }
      return (nonce: known.nonce, isReplay: true, sessionId: known.sessionId);
    }
    final nonce = newUuidHex();
    if (_written++ % 32 == 0) _prune(now);
    _storage.write(
      name,
      jsonEncode({
        'f': fingerprint,
        'n': nonce,
        't': now.millisecondsSinceEpoch,
      }),
    );
    return (nonce: nonce, isReplay: false, sessionId: null);
  }

  /// Records which session the request of [key] went to.
  void bind(Principal by, String route, String? key, String sessionId) {
    if (key == null) return;
    final name = _name(by, route, key);
    final known = tryDecodeJsonObject(_storage.read(name) ?? '');
    if (known == null) return;
    _storage.write(name, jsonEncode({...known, 's': sessionId}));
  }

  /// Forgets a claim whose request was refused before it did anything.
  void release(Principal by, String route, String? key) {
    if (key == null) return;
    _storage.write(_name(by, route, key), null);
  }

  static String _name(Principal by, String route, String key) =>
      '$_prefix${_digest('${by.id}\n$route\n$key')}';

  void _prune(DateTime now) {
    final entries = <(String, DateTime)>[];
    for (final MapEntry(:key, :value) in _storage.readAll(_prefix).entries) {
      final entry = _read(value);
      if (entry == null || now.difference(entry.at) >= retention) {
        _storage.write(key, null);
      } else {
        entries.add((key, entry.at));
      }
    }
    if (entries.length <= maxEntries) return;
    entries.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (key, _) in entries.take(entries.length - maxEntries)) {
      _storage.write(key, null);
    }
  }

  static ({String fingerprint, String nonce, String? sessionId, DateTime at})?
  _read(String? text) {
    final json = text == null ? null : tryDecodeJsonObject(text);
    final fingerprint = json?.str('f');
    final nonce = json?.str('n');
    final at = json?.integer('t');
    if (fingerprint == null || nonce == null || at == null) return null;
    return (
      fingerprint: fingerprint,
      nonce: nonce,
      sessionId: json?.str('s'),
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }

  static String _digest(String text) =>
      sha256.convert(utf8.encode(text)).toString();
}
