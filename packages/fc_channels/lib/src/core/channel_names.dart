import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show KeyValueStore;

import '../adapter/channel_event.dart';
import 'channel_rules.dart';
import 'text.dart';

/// What the people and groups in the settings of a channel call themselves.
///
/// The settings know only ids, which tell the owner nothing. Names are learned
/// from what arrives, and kept for ids that the settings name.
final class ChannelNames {
  ChannelNames(
    this._storage,
    String channel, {
    required this._rules,
    required this._onChanged,
  }) : _key = 'channels.$channel.names' {
    final stored = tryDecodeJsonObject(_storage.read(_key)) ?? const {};
    for (final MapEntry(:key, :value) in stored.entries) {
      if (value is String) _names[key] = value;
    }
  }

  static const int _nameLength = 80;

  /// Of people and groups that were removed. Whoever takes that back sees their
  /// names again.
  static const int _maxUnused = 100;

  final KeyValueStore _storage;
  final ChannelRules Function() _rules;
  final void Function() _onChanged;
  final String _key;
  final Map<String, String> _names = {};

  /// By id, of those in the settings.
  Map<String, String> get known {
    if (_names.isEmpty) return const {};
    final ids = _rules().ids;
    return Map.unmodifiable({
      for (final MapEntry(:key, :value) in _names.entries)
        if (ids.contains(key)) key: value,
    });
  }

  /// Learns who wrote [event] and where.
  void learn(ChannelEvent event) {
    final ChannelEvent(:chat, :sender) = event;
    learnAll({
      for (final id in {sender.id, ...sender.aliases})
        id: sender.name ?? sender.handle,
      if (chat.kind == ChatKind.group) chat.id: chat.title,
    });
  }

  void learnAll(Map<String, String?> names) {
    final ids = _rules().ids;
    var isNew = false;
    for (final MapEntry(key: id, value: said) in names.entries) {
      final name = label(said ?? '', _nameLength);
      if (name.isEmpty || !ids.contains(id) || _names[id] == name) continue;
      _names[id] = name;
      isNew = true;
    }
    if (!isNew) return;
    final unused = [
      for (final id in _names.keys)
        if (!ids.contains(id)) id,
    ];
    unused.reversed.skip(_maxUnused).forEach(_names.remove);
    _save();
  }

  /// Forgets everything once the settings name nobody, as after the owner
  /// removed the channel.
  void settle() {
    if (_names.isNotEmpty && _rules().ids.isEmpty) clear();
  }

  void clear() {
    if (_names.isEmpty) return;
    _names.clear();
    _save();
  }

  void _save() {
    _storage.write(_key, _names.isEmpty ? null : canonicalJson(_names));
    _onChanged();
  }
}
