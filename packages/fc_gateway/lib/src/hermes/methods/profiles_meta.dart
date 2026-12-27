import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// What clients note about a profile, such as the color of its bubble. Each key
/// has a revision, so that two clients do not overwrite each other.
final class ProfileNotes {
  ProfileNotes(this._runtime, String agentId)
    : _key = agentKey(agentId, 'hermes.notes');

  final ClawRuntime _runtime;
  final String _key;

  static const int maxBytes = 64 * 1024;

  ({JsonMap values, JsonMap revisions}) read() {
    final stored = _runtime.storage.read(_key);
    final json = stored == null ? null : asJsonMap(jsonDecode(stored));
    return (
      values: {...?json?.object('values')},
      revisions: {...?json?.object('revisions')},
    );
  }

  /// Merges [changes] key by key; a null value removes the key. With
  /// [expected] revisions, nothing is written when one of them is stale.
  /// `applied` is empty when the notes would grow beyond [maxBytes].
  JsonMap merge(JsonMap changes, JsonMap? expected) {
    final (:values, :revisions) = read();
    int revisionOf(String key) => revisions.integer(key) ?? 0;
    if (expected != null) {
      final conflicts = {
        for (final key in changes.keys)
          if (expected[key] != revisionOf(key))
            key: {'expected': expected[key], 'actual': revisionOf(key)},
      };
      if (conflicts.isNotEmpty) {
        return {
          'ui_meta': false,
          'ui_meta_conflicts': conflicts,
          'ui_meta_revisions': {
            for (final key in changes.keys) key: revisionOf(key),
          },
        };
      }
    }
    for (final MapEntry(:key, :value) in changes.entries) {
      value == null ? values.remove(key) : values[key] = value;
      revisions[key] = revisionOf(key) + 1;
    }
    final encoded = jsonEncode({'values': values, 'revisions': revisions});
    if (utf8.encode(encoded).length > maxBytes) return {'ui_meta': false};
    _runtime.storage.write(_key, encoded);
    return {
      'ui_meta': true,
      'ui_meta_revisions': {
        for (final key in changes.keys) key: revisionOf(key),
      },
    };
  }
}
