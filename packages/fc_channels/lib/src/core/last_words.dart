import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

import '../adapter/channel_event.dart';

/// What somebody wrote to the agent last.
@immutable
final class Said {
  const Said({required this.id, required this.text, required this.at});

  /// [MessageReceived.id].
  final String id;
  final String text;
  final DateTime at;
}

/// Remembers the last message of each person in each chat, also after a restart,
/// so that a change of it can be told from a change of nothing. A command or an
/// answer to a question is none that can be corrected: it had its effect.
final class LastWords {
  LastWords(this._storage, String channel, this._clock)
    : _prefix = 'channels.$channel.said.' {
    for (final MapEntry(:key, :value) in _storage.readAll(_prefix).entries) {
      final json = tryDecodeJsonObject(value);
      final said = Said(
        id: json?.str('id') ?? '',
        text: json?.str('text') ?? '',
        at: dateTimeFromEpochSeconds(json?.number('at') ?? 0),
      );
      _said[key.substring(_prefix.length)] = said;
    }
    _forgetOld();
  }

  /// More people than write to one agent at the same time.
  static const int _most = 50;

  /// Nobody waits longer for an answer.
  static const Duration _longest = Duration(hours: 24);

  final KeyValueStore _storage;
  final Clock _clock;
  final String _prefix;
  final Map<String, Said> _said = {};

  static String _keyOf(ChannelEvent event) =>
      canonicalJson([event.chat.id, event.chat.threadId, event.sender.id]);

  /// What the message of [edit] said before. Null when its words are the same, as
  /// when only a link in it got a preview, and when it is not the last one.
  Said? changedBy(MessageEdited edit) => switch (_said[_keyOf(edit)]) {
    final said?
        when said.id == edit.originalId &&
            edit.text.trim().isNotEmpty &&
            edit.text.trim() != said.text.trim() =>
      said,
    _ => null,
  };

  /// Whether the last message already says what [edit] does.
  bool isSaid(MessageEdited edit) {
    final said = _said[_keyOf(edit)];
    return said != null &&
        said.id == edit.originalId &&
        said.text.trim() == edit.text.trim();
  }

  /// On disk when this returns.
  void note(MessageReceived message) {
    _forgetOld();
    forget(message);
    _keep(
      _keyOf(message),
      Said(id: message.id, text: message.text, at: message.at),
    );
  }

  /// Keeps what [edit] says now, unless its sender has written something else.
  void correct(MessageEdited edit) {
    if (changedBy(edit) case Said(:final id, :final at)) {
      _keep(_keyOf(edit), Said(id: id, text: edit.text, at: at));
    }
  }

  /// [message] is the last one of its sender, and cannot be corrected.
  void forget(MessageReceived message) => _drop(_keyOf(message));

  /// For another account.
  void clear() => [..._said.keys].forEach(_drop);

  void _forgetOld() {
    final now = _clock.now();
    for (final MapEntry(:key, value: said) in _said.entries.toList()) {
      if (_said.length >= _most || now.difference(said.at) > _longest) {
        _drop(key);
      }
    }
  }

  void _keep(String key, Said said) {
    _said[key] = said;
    _storage.write(
      '$_prefix$key',
      canonicalJson({
        'id': said.id,
        'text': said.text,
        'at': said.at.epochSeconds,
      }),
    );
  }

  void _drop(String key) {
    if (_said.remove(key) != null) _storage.write('$_prefix$key', null);
  }
}
