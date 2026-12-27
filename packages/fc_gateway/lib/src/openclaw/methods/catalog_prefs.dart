import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import 'method_table.dart';

/// Bounds of what one client may keep here.
const int _maxEntries = 64;
const int _maxBytes = 16 * 1024;

/// Small settings a client keeps at the gateway, such as its colors. Each
/// client has its own.
final class ClientPrefs {
  ClientPrefs(this._storage, String clientId)
    : _key = 'openclaw.prefs.$clientId';

  final KeyValueStore _storage;
  final String _key;

  JsonMap get entries => switch (_storage.read(_key)) {
    final text? => tryDecodeJsonObject(text) ?? const {},
    null => const {},
  };

  /// A null value removes its key.
  void save(JsonMap changes) {
    final next = {...entries};
    for (final MapEntry(:key, :value) in changes.entries) {
      if (value == null) {
        next.remove(key);
      } else {
        next[key] = value;
      }
    }
    final text = jsonEncode(next);
    if (next.length > _maxEntries || utf8.encode(text).length > _maxBytes) {
      throw const OpenClawError.invalid('too many preferences');
    }
    _storage.write(_key, next.isEmpty ? null : text);
  }
}

/// Adds `users.prefs.*`, and refuses `users.self`, which the apps ask for
/// without looking: this gateway has devices, not user accounts.
void registerPrefs(MethodTable table) {
  table
    ..add(
      'users.self',
      (_) => throw const OpenClawError.forbidden(
        'users.self requires an authenticated user',
      ),
      scope: Scope.read,
      isAdvertised: false,
    )
    ..add('users.prefs.get', (call) {
      final keys = call.params.strings('keys', max: _maxEntries);
      final all = ClientPrefs(call.runtime.storage, call.caller.id).entries;
      return {
        'status': 'ok',
        'entries': {
          for (final MapEntry(:key, :value) in all.entries)
            if (keys == null || keys.contains(key)) key: value,
        },
      };
    }, scope: Scope.read)
    ..add('users.prefs.set', (call) {
      call.params.require(const ['entries']);
      final entries = call.params.object('entries')!.values;
      ClientPrefs(call.runtime.storage, call.caller.id).save(entries);
      return {'status': 'ok'};
    }, scope: Scope.read);
}
