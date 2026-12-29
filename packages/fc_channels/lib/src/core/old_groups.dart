import 'dart:convert';

import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import 'channel_rules.dart';

/// Chats of version 1 of which nobody knows whether they are groups.
///
/// It answered every message in the channels of a Discord server and did not
/// write down which of its chats those were. The first message of a group tells,
/// and from then on the group stands in the settings, where the owner can
/// change it.
final class OldGroups {
  OldGroups(this._runtime, this._channel)
    : _key = 'channels.$_channel.old_groups' {
    final stored = _runtime.storage.read(_key);
    if (stored == null) return;
    try {
      if (jsonDecode(stored) case final List<Object?> ids) {
        _ids.addAll(ids.whereType<String>());
      }
    } on FormatException {
      // Those groups ask the owner, like any other.
    }
  }

  final ClawRuntime _runtime;
  final String _channel;
  final String _key;
  final Set<String> _ids = {};

  /// Turns the group of [event] on if version 1 answered in it. Completes when
  /// the settings say so.
  Future<void> settle(ChannelEvent event, ChannelRules rules) async {
    final chat = event.chat;
    if (chat.kind != ChatKind.group || !_ids.contains(chat.id)) return;
    if (!rules.groups.containsKey(chat.id)) {
      await _runtime.config.patch({
        'channels': {
          _channel: {
            'groups': {
              chat.id: {'enabled': true, 'require_mention': false},
            },
          },
        },
      });
    }
    _ids.remove(chat.id);
    _save();
  }

  /// For another account, which was in none of them.
  void clear() {
    if (_ids.isEmpty) return;
    _ids.clear();
    _save();
  }

  void _save() => _runtime.storage.write(
    _key,
    _ids.isEmpty ? null : jsonEncode(_ids.toList()),
  );
}
