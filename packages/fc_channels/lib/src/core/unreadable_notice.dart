import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import 'prompt_desk.dart';

/// Says in a direct chat that the agent cannot read a message. Once a day is
/// enough: some clients send many of them.
final class UnreadableNotice {
  UnreadableNotice(this._runtime, this._desk, {required this._clock});

  static const Duration _pause = Duration(days: 1);

  final ClawRuntime _runtime;
  final PromptDesk _desk;
  final Clock _clock;

  String get _key => 'channels.${_desk.channel}.unreadable';

  Future<void> answer(MessageReceived message) async {
    _desk.markHandled(message);
    if (message.chat.kind != ChatKind.direct || !_isDue(message.chat)) return;
    await _desk.reply(
      message,
      _runtime.say(
        'I cannot read this kind of message. Send it as text or as a file.',
      ),
    );
  }

  /// Whether [chat] did not hear it lately. From now on it did.
  bool _isDue(ChatRef chat) {
    final now = _clock.now().millisecondsSinceEpoch;
    final stored = tryDecodeJsonObject(_runtime.storage.read(_key));
    final said = {
      for (final MapEntry(:key, :value) in (stored ?? const {}).entries)
        // One in the future comes from a wrong clock.
        if (value is int && value <= now && now - value < _pause.inMilliseconds)
          key: value,
    };
    if (said.containsKey(chat.id)) return false;
    _runtime.storage.write(_key, jsonEncode({...said, chat.id: now}));
    return true;
  }
}
