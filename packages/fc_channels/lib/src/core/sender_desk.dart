import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import 'channel_rules.dart';
import 'text.dart';

/// Where strangers wait until the owner has decided about them.
///
/// What they wrote is shown to the owner only. It never reaches the agent and
/// is never logged.
final class SenderDesk {
  SenderDesk(
    this._runtime, {
    required this.channel,
    required this._name,
    required this._clock,
    required this._random,
    required this._onChanged,
  }) : _key = 'channels.$channel.requests' {
    final json = tryDecodeJsonObject(_runtime.storage.read(_key));
    if (json == null) return;
    _waiting.addAll(json.objects('waiting').map(_Stranger.tryParse).nonNulls);
    for (final MapEntry(:key, :value)
        in (json.object('denied') ?? const {}).entries) {
      if (value is int) _deniedUntil[key] = value;
    }
  }

  static const Duration silence = Duration(days: 30);
  static const Duration _betweenReplies = Duration(days: 1);
  static const int _maxDenied = 200;
  static const int _previewLength = 120;
  static const int _nameLength = 80;

  final ClawRuntime _runtime;
  final String channel;

  /// What people call the messenger.
  final String _name;
  final Clock _clock;
  final Random _random;
  final void Function() _onChanged;
  final String _key;
  final List<_Stranger> _waiting = [];

  /// Epoch milliseconds, by sender or group.
  final Map<String, int> _deniedUntil = {};

  /// Oldest first.
  List<SenderRequest> get requests => [
    for (final stranger in _waiting)
      if (!_isExpired(stranger)) stranger.request(channel),
  ];

  /// Whether the owner has turned down the person or group [id] not long ago.
  bool isDenied(String id) =>
      (_deniedUntil[id] ?? 0) > _clock.now().millisecondsSinceEpoch;

  bool _isExpired(_Stranger stranger) =>
      _clock.now().difference(stranger.createdAt) >= SenderRequest.keptFor;

  /// Notes that somebody unknown wrote, or that the bot was addressed in an
  /// unknown group. Returns the answer they get, or null when they get none:
  /// they had one today, they were turned down, or the list is full. A group is
  /// never answered, because everybody in it would read it.
  String? knock(MessageReceived event) {
    final isGroup = event.chat.kind == ChatKind.group;
    final ids = isGroup
        ? {event.chat.id}
        : {event.sender.id, ...event.sender.aliases};
    final now = _clock.now();
    _removeWhere(_isExpired);
    _deniedUntil.removeWhere((_, until) => until <= now.millisecondsSinceEpoch);
    if (ids.any(_deniedUntil.containsKey)) return null;
    var stranger = _waiting
        .where((waiting) => ids.contains(waiting.senderId))
        .firstOrNull;
    if (stranger == null) {
      if (_waiting.length >= SenderRequest.maxWaiting) return null;
      stranger = _Stranger(
        id: newUuidHex(),
        senderId: isGroup ? event.chat.id : event.sender.id,
        aliases: isGroup ? const {} : event.sender.aliases,
        name: switch (isGroup
            ? event.chat.title
            : event.sender.name ?? event.sender.handle) {
          null => null,
          final name => label(name, _nameLength),
        },
        code: _newCode(),
        isGroup: isGroup,
        preview: label(event.shownText, _previewLength),
        createdAt: now,
        chatId: event.chat.id,
        threadId: event.chat.threadId,
      );
      _waiting.add(stranger);
      _tellOwner(stranger);
    } else if (isGroup || !_mayReply(stranger, now)) {
      return null;
    }
    if (!isGroup) stranger.repliedAt = now;
    _save();
    return isGroup
        ? null
        : _runtime.say(
            'Hello. I only answer people my owner has allowed, and I have '
            'asked about you. Your code is {code}. Once you are allowed, I '
            'will tell you here.',
            {'code': stranger.code},
          );
  }

  /// Says that somebody waits. What they wrote is left for the app, where it is
  /// clear that a stranger wrote it.
  void _tellOwner(_Stranger stranger) => _runtime.host.notifier.show(
    HostNotice(
      kind: NoticeKind.sender,
      id: _noticeOf(stranger),
      agentId: '',
      title: stranger.name ?? stranger.senderId,
      body: stranger.isGroup
          ? _runtime.say(
              'The agent was mentioned in a new group on {messenger}.',
              {'messenger': _name},
            )
          : _runtime.say('Somebody new wrote to the agent on {messenger}.', {
              'messenger': _name,
            }),
    ),
  );

  static String _noticeOf(_Stranger stranger) => 'sender:${stranger.id}';

  void _removeWhere(bool Function(_Stranger stranger) test) =>
      _waiting.removeWhere((stranger) {
        final isOver = test(stranger);
        if (isOver) _runtime.host.notifier.dismiss(_noticeOf(stranger));
        return isOver;
      });

  static bool _mayReply(_Stranger stranger, DateTime now) =>
      switch (stranger.repliedAt) {
        null => true,
        final last => now.difference(last) >= _betweenReplies,
      };

  /// Without letters and digits that look alike.
  String _newCode() {
    const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    return String.fromCharCodes([
      for (var i = 0; i < 6; i++)
        alphabet.codeUnitAt(_random.nextInt(alphabet.length)),
    ]);
  }

  _Stranger? _find(String requestId) => _waiting
      .where((stranger) => stranger.id == requestId && !_isExpired(stranger))
      .firstOrNull;

  /// Lets them write from now on and says so, or keeps them silent for 30 days.
  /// Nothing is removed when the configuration cannot be written. Returns all ids
  /// of whoever it was about.
  Future<Set<String>> decide(String requestId, {required bool allow}) async {
    final stranger = _find(requestId);
    if (stranger == null) return const {};
    if (allow) {
      await _runtime.config.patch({
        'channels': {channel: _permissionFor(stranger)},
      });
    } else {
      _deniedUntil[stranger.senderId] = _clock
          .now()
          .add(silence)
          .millisecondsSinceEpoch;
      while (_deniedUntil.length > _maxDenied) {
        _deniedUntil.remove(_deniedUntil.keys.first);
      }
    }
    _removeWhere((waiting) => waiting == stranger);
    _save();
    if (!allow) return stranger.ids;
    await _runtime.deliveries.enqueue(
      OutgoingMessage(
        target: DeliveryTarget(
          channel: channel,
          chatId: stranger.chatId,
          threadId: stranger.threadId,
        ),
        text: stranger.isGroup
            ? _runtime.say(
                'I can answer in this group now. Mention me when you need me.',
              )
            : _runtime.say('You can write to me now.'),
      ),
    );
    return stranger.ids;
  }

  JsonMap _permissionFor(_Stranger stranger) {
    if (stranger.isGroup) {
      return {
        'groups': {
          stranger.senderId: {'enabled': true, 'require_mention': true},
        },
      };
    }
    final settings = _runtime.config.snapshot.values
        .object('channels')
        ?.object(channel);
    return {
      'allow_from': {
        ...?settings?.list('allow_from').map((id) => '$id'),
        stranger.senderId,
      }.toList(),
    };
  }

  /// Forgets requests the owner answered by changing the settings.
  void settle(ChannelRules rules) {
    final before = _waiting.length;
    _removeWhere(
      (stranger) => stranger.isGroup
          ? rules.groups.containsKey(stranger.senderId)
          : rules.mayWrite(
              SenderRef(id: stranger.senderId, aliases: stranger.aliases),
            ),
    );
    if (_waiting.length != before) _save();
  }

  /// For another account: nobody who waits has written to that one.
  void clear() {
    if (_waiting.isEmpty && _deniedUntil.isEmpty) return;
    _removeWhere((_) => true);
    _deniedUntil.clear();
    _save();
  }

  void _save() {
    _runtime.storage.write(
      _key,
      _waiting.isEmpty && _deniedUntil.isEmpty
          ? null
          : canonicalJson({
              'waiting': [for (final stranger in _waiting) stranger.toJson()],
              'denied': _deniedUntil,
            }),
    );
    _onChanged();
  }
}

final class _Stranger {
  _Stranger({
    required this.id,
    required this.senderId,
    required this.aliases,
    required this.name,
    required this.code,
    required this.isGroup,
    required this.preview,
    required this.createdAt,
    required this.chatId,
    required this.threadId,
    this.repliedAt,
  });

  static _Stranger? tryParse(JsonMap json) {
    try {
      final repliedAt = json.integer('replied_at');
      return _Stranger(
        id: json.requireStr('id'),
        senderId: json.requireStr('sender'),
        aliases: {...json.strings('aliases')},
        name: json.str('name'),
        code: json.requireStr('code'),
        isGroup: json.flag('group'),
        preview: json.str('preview') ?? '',
        createdAt: _time(json.requireInt('created_at')),
        chatId: json.requireStr('chat'),
        threadId: json.str('thread'),
        repliedAt: repliedAt == null ? null : _time(repliedAt),
      );
    } on JsonShapeError {
      // They can write again.
      return null;
    }
  }

  static DateTime _time(int milliseconds) =>
      DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);

  final String id;

  /// The sender, or the chat of a group.
  final String senderId;

  /// Other ids of the sender, which the owner may know them by.
  final Set<String> aliases;
  final String? name;
  final String code;
  final bool isGroup;
  final String preview;
  final DateTime createdAt;
  final String chatId;
  final String? threadId;
  DateTime? repliedAt;

  Set<String> get ids => {senderId, ...aliases};

  SenderRequest request(String channel) => SenderRequest(
    id: id,
    channel: channel,
    senderId: senderId,
    code: code,
    createdAt: createdAt,
    senderName: name,
    isGroup: isGroup,
    preview: preview,
  );

  JsonMap toJson() => withoutNulls({
    'id': id,
    'sender': senderId,
    'aliases': aliases.isEmpty ? null : [...aliases],
    'name': name,
    'code': code,
    'group': isGroup,
    'preview': preview,
    'created_at': createdAt.millisecondsSinceEpoch,
    'chat': chatId,
    'thread': threadId,
    'replied_at': repliedAt?.millisecondsSinceEpoch,
  });
}
