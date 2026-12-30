import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'chat_origin.dart';
import 'text.dart';

final Logger _log = Logger('fc.channels');

/// Ends conversations with others than the owner that no person would have. While
/// nobody has said who that is, everybody can be such a machine.
///
/// Another machine can be the one who writes: where everybody gets an answer, and
/// also with a friend who has an agent too. Two of them never stop, and the owner
/// pays for each answer.
final class StrangerBrake {
  StrangerBrake(this._runtime, ChannelKind kind, {required this._clock})
    : _channel = kind.id,
      _name = kind.name,
      _key = 'channels.${kind.id}.silent' {
    final stored = tryDecodeJsonObject(_runtime.storage.read(_key)) ?? const {};
    for (final MapEntry(:key, :value) in stored.entries) {
      if (value is int) _silentUntil[key] = value;
    }
  }

  /// One answer in a minute, for an hour without a pause.
  static const int mostInAnHour = 60;

  /// The same for one person in a group, where a lively evening has more short
  /// messages and the agent keeps quiet about many of them.
  static const int mostInAnHourInGroup = 120;

  /// How many times as many it takes to silence somebody who may be the owner. A
  /// person types that much on a busy evening, and two machines are soon there.
  static const int patienceWithOwner = 3;
  static const Duration silence = Duration(hours: 6);

  /// How long the owner knows of a chat without being told again.
  static const Duration _remembered = Duration(days: 30);
  static const int _maxSilent = 200;

  final ClawRuntime _runtime;
  final Clock _clock;
  final String _channel;
  final String _name;
  final String _key;

  /// When messages were taken, by [_keyOf]. Only in memory: after a restart the
  /// same number is taken once more at most.
  final Map<String, List<DateTime>> _taken = {};

  /// Epoch milliseconds, by [_keyOf]. An entry stays for [_remembered] after its
  /// time, or the owner would be told every day of the same machine.
  final Map<String, int> _silentUntil = {};

  /// The others in a group go on getting answers.
  static String _keyOf(ChatRef chat, SenderRef sender) =>
      chat.kind == ChatKind.group ? '${chat.id} ${sender.id}' : chat.id;

  /// Counts a message of [sender] in [chat] that wants an answer.
  /// False when it gets none. While nobody has said who the owner is,
  /// [mayBeOwner] says that it could be them.
  bool take(ChatRef chat, SenderRef sender, {bool mayBeOwner = false}) {
    final now = _clock.now();
    final key = _keyOf(chat, sender);
    if (_silentUntil[key] case final until?
        when now.millisecondsSinceEpoch < until) {
      return false;
    }
    _taken.removeWhere(
      (_, times) => now.difference(times.last) >= const Duration(hours: 1),
    );
    final times = _taken[key] ??= [];
    times.removeWhere(
      (time) => now.difference(time) >= const Duration(hours: 1),
    );
    final usual = chat.kind == ChatKind.group
        ? mostInAnHourInGroup
        : mostInAnHour;
    final most = mayBeOwner ? usual * patienceWithOwner : usual;
    if (times.length < most) {
      times.add(now);
      return true;
    }
    _taken.remove(key);
    _fallSilent(key, chat, shortLabel(sender), now);
    return false;
  }

  void _fallSilent(String key, ChatRef chat, String name, DateTime now) {
    _log.warning('$_channel: a chat is silent for a while');
    final oldest = now.subtract(_remembered).millisecondsSinceEpoch;
    _silentUntil.removeWhere((_, until) => until < oldest);
    final wasTold = _silentUntil.remove(key) != null;
    _silentUntil[key] = now.add(silence).millisecondsSinceEpoch;
    while (_silentUntil.length > _maxSilent) {
      _silentUntil.remove(_silentUntil.keys.first);
    }
    _runtime.storage.write(_key, canonicalJson(_silentUntil));
    if (wasTold) return;
    final say = _runtime.say;
    _runtime.host.notifier.show(
      HostNotice(
        kind: NoticeKind.failure,
        // The app opens the page of the messenger when somebody taps on it.
        id: 'channel-$_channel',
        agentId: '',
        title: say('Too many messages on {messenger}', {'messenger': _name}),
        body: chat.kind == ChatKind.group
            ? say(
                '{name} wrote more in the group “{group}” than a person can, so '
                'another program may be answering. Your agent does not answer '
                'it there for {hours} hours.',
                {
                  'name': label(name, 80),
                  'group': label(chat.title ?? chat.id, 80),
                  'hours': silence.inHours,
                },
              )
            : say(
                '{name} wrote more than a person can, so another program may be '
                'answering. Your agent is silent in that chat for {hours} hours.',
                {'name': label(name, 80), 'hours': silence.inHours},
              ),
      ),
    );
  }

  /// For another account.
  void clear() {
    _taken.clear();
    if (_silentUntil.isEmpty) return;
    _silentUntil.clear();
    _runtime.storage.write(_key, null);
  }
}
