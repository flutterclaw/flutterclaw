import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import 'channel_rules.dart';
import 'chat_origin.dart';

final Logger _log = Logger('fc.channels.old_chats');

/// Lets the chats of version 1 go on that it knew by nothing but an id.
///
/// It answered every message on a Discord server, and where its list of people
/// was empty it answered everybody. Which of its chats were groups, and who was
/// in the private ones of Discord and Slack, is known with their next message.
/// Then, before anything is decided about that message:
///
/// - the group stands in the settings, where the owner can change it,
/// - the only person who wrote in private is let in. Of several nobody can tell
///   which one is the owner, so they are offered when the app asks for that,
/// - the conversation goes on where this version looks for it.
///
/// All of it can be done again, so nothing is lost when the app ends in between.
final class OldChats {
  OldChats(
    this._runtime,
    this._channel, {
    required this._rules,
    required this._ownId,
    required this._isDenied,
    required this._isPrivate,
    required this._onMet,
  }) {
    _groups.addAll(_listIn(_decoded('old_groups')));
    final people = asJsonMap(_decoded('old_people'));
    _people.addAll(_listIn(people?['people']));
    _chats.addAll(_listIn(people?['chats']));
  }

  final ClawRuntime _runtime;
  final String _channel;
  final ChannelRules Function() _rules;

  /// The account of the channel itself.
  final String? Function() _ownId;

  /// Whether the owner has turned down a person or a group.
  final bool Function(String id) _isDenied;

  /// Whether a chat is with one person. Can fail.
  final Future<bool> Function(String chatId) _isPrivate;

  /// Somebody of version 1 is known now, by a message of theirs.
  final void Function(MessageReceived message) _onMet;

  /// Chats that may be groups.
  final Set<String> _groups = {};

  /// Chats that are with one person, or could be, of whom nothing is known. Only
  /// where everybody could write.
  final Set<String> _chats = {};
  final Set<String> _people = {};

  /// Messages keep their order while something is found out.
  final Mutex _order = Mutex();

  /// Whoever wrote where everybody could, as far as they are known. One of them
  /// may be the owner.
  Iterable<String> get people => _people;

  /// Does all of that for the chat of [event].
  Future<void> settle(ChannelEvent event) async {
    if (_groups.isEmpty && _chats.isEmpty && event.chat.formerly.isEmpty) {
      return;
    }
    await _order.run(() async {
      if (event.chat.kind == ChatKind.group) {
        await _turnOn(event.chat);
      } else {
        if (_groups.remove(event.chat.id)) _saveGroups();
        if (event is MessageReceived) await _meet(event);
      }
      await _goOnIn(event.chat);
    });
  }

  /// Version 1 answered everything in it.
  Future<void> _turnOn(ChatRef group) async {
    // The rules know the group, and version 1 perhaps only a thread in it.
    final ids = {group.id, for (final before in group.formerly) before.id};
    if (!ids.any(_groups.contains)) return;
    if (!_rules().groups.containsKey(group.id) && !_isDenied(group.id)) {
      await _change({
        'groups': {
          group.id: {'enabled': true, 'require_mention': false},
        },
      });
    }
    _groups.removeAll(ids);
    _saveGroups();
  }

  Future<void> _meet(MessageReceived message) async {
    final MessageReceived(:chat, :sender) = message;
    if (!_chats.contains(chat.id) || sender.isBot || sender.id == _ownId()) {
      return;
    }
    final policy = _rules().directPolicy;
    // As the update has left it, unless the owner has decided something else.
    if (policy != DirectPolicy.ask && policy != DirectPolicy.open) return;
    final isNew = !_rules().mayWrite(sender) && !_isDenied(sender.id);
    if (isNew) {
      final bool isOnly;
      try {
        isOnly = !await _isThereAnother(chat.id);
      } on Exception catch (error) {
        // Until it is known they are like anybody who was not let in.
        _log.info('$_channel: a chat of version 1 waits: ${error.runtimeType}');
        return;
      }
      if (isOnly && _rules().allowFrom.isEmpty) {
        await _change({
          'allow_from': [sender.id],
        });
      } else {
        _people.add(sender.id);
      }
    }
    _chats.remove(chat.id);
    _savePeople();
    if (isNew) _onMet(message);
  }

  /// Whether somebody else than the one in [chatId] wrote in private. Forgets the
  /// chats that turn out to be something else.
  Future<bool> _isThereAnother(String chatId) async {
    if (_people.isNotEmpty) return true;
    for (final id in _chats.difference({chatId})) {
      if (await _isPrivate(id)) return true;
      _chats.remove(id);
    }
    return false;
  }

  Future<void> _goOnIn(ChatRef chat) async {
    if (chat.formerly.isEmpty) return;
    final agentId = _rules().agentOf(chat) ?? _runtime.agents.defaultAgent.id;
    final here = chatRouteOf(agentId, _channel, chat);
    for (final before in chat.formerly) {
      await _runtime.sessions.moveChat(
        chatRouteOf(agentId, _channel, before),
        to: here,
      );
    }
  }

  /// The owner has decided about the person with these [ids].
  void forget(Set<String> ids) {
    if (!_people.any(ids.contains)) return;
    _people.removeAll(ids);
    _savePeople();
  }

  /// The owner has said who they are.
  void forgetPeople() {
    if (_people.isEmpty && _chats.isEmpty) return;
    _people.clear();
    _chats.clear();
    _savePeople();
  }

  /// For another account, which knew none of them.
  void clear() {
    forgetPeople();
    if (_groups.isEmpty) return;
    _groups.clear();
    _saveGroups();
  }

  Future<void> _change(JsonMap settings) => _runtime.config.patch({
    'channels': {_channel: settings},
  });

  void _saveGroups() => _runtime.storage.write(
    _keyOf('old_groups'),
    _groups.isEmpty ? null : jsonEncode([..._groups]),
  );

  void _savePeople() => _runtime.storage.write(
    _keyOf('old_people'),
    _people.isEmpty && _chats.isEmpty
        ? null
        : jsonEncode({
            'people': [..._people],
            'chats': [..._chats],
          }),
  );

  String _keyOf(String name) => 'channels.$_channel.$name';

  /// Null without a value, and for one that is damaged: then the owner is asked,
  /// as about anybody else.
  Object? _decoded(String name) {
    try {
      return jsonDecode(_runtime.storage.read(_keyOf(name)) ?? 'null');
    } on FormatException {
      return null;
    }
  }

  static Iterable<String> _listIn(Object? value) =>
      value is List<Object?> ? value.whereType<String>() : const [];
}
