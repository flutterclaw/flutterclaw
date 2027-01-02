import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import 'channel_rules.dart';
import 'text.dart';
import 'waiting_sender.dart';

/// Where strangers wait until the owner has decided about them.
///
/// What they wrote is shown to the owner only. It never reaches the agent and
/// is never logged.
///
/// While the owner has not said which account is theirs, everybody could be them.
/// Then also those are here who get answers already: without this question the
/// owner would be treated like anybody else in their own chat, and never know why.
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
    _waiting.addAll(
      json.objects('waiting').map(WaitingSender.tryParse).nonNulls,
    );
    for (final MapEntry(:key, :value)
        in (json.object('denied') ?? const {}).entries) {
      if (value is int) _deniedUntil[key] = value;
    }
    _others.addAll(json.strings('others'));
    _asked.addAll(json.strings('asked'));
  }

  static const Duration silence = Duration(days: 30);
  static const Duration _betweenReplies = Duration(days: 1);
  static const Duration _betweenQuestions = Duration(hours: 1);
  static const int _maxDenied = 200;
  static const int _maxPeople = 200;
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
  final List<WaitingSender> _waiting = [];

  /// Epoch milliseconds, by sender or group.
  final Map<String, int> _deniedUntil = {};

  /// Of whom the owner has said that it is somebody else.
  final Set<String> _others = {};

  /// About whom the owner has been asked with a notification whether it is them.
  final Set<String> _asked = {};

  /// Oldest first.
  List<SenderRequest> get requests => [
    for (final stranger in _waiting)
      if (!_isExpired(stranger)) stranger.request(channel),
  ];

  /// Whether the owner has turned down the person or group [id] not long ago.
  bool isDenied(String id) =>
      (_deniedUntil[id] ?? 0) > _clock.now().millisecondsSinceEpoch;

  /// Whether the owner has said that [sender] is somebody else.
  bool isSomebodyElse(SenderRef sender) =>
      {sender.id, ...sender.aliases}.any(_others.contains);

  bool _isExpired(WaitingSender stranger) =>
      _clock.now().difference(stranger.createdAt) >= SenderRequest.keptFor;

  /// Notes that somebody unknown wrote, or that the bot was addressed in an
  /// unknown group. Returns the answer they get, or null when they get none:
  /// they had one today, they were turned down, or the list is full. A group is
  /// never answered, because everybody in it would read it.
  ///
  /// Where [isOwnerKnown] is false they can be the owner, who is asked that too.
  String? knock(MessageReceived event, {bool isOwnerKnown = true}) {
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
      final others = _waiting.where((waiting) => !waiting.isAnswered);
      if (others.length >= SenderRequest.maxWaiting) return null;
      stranger = _strangerOf(event, mayBeOwner: !isGroup && !isOwnerKnown);
      _waiting.add(stranger);
      _tellOwner(stranger);
    } else if (isGroup || !_mayReply(stranger, now)) {
      return null;
    }
    if (!isGroup) stranger.repliedAt = now;
    _save();
    return isGroup
        ? null
        // The same words whether the owner is known or not. Somebody who wants to
        // pass for them must not hear that it would be worth a try.
        : _runtime.say(
            'Hello. I only answer people my owner has allowed, and I have '
            'asked about you. Your code is {code}. If I am your own agent, open '
            'the app on your phone and confirm that it is you. If not, I will '
            'tell you here once you are allowed.',
            {'code': stranger.code},
          );
  }

  /// Asks whether the sender of [event], who gets an answer, is the owner. Nothing
  /// is said to them.
  void greet(MessageReceived event) {
    final ids = {event.sender.id, ...event.sender.aliases};
    if (isSomebodyElse(event.sender)) return;
    _removeWhere(_isExpired);
    if (_waiting.any((waiting) => ids.contains(waiting.senderId))) return;
    final asked = _waiting.where((waiting) => waiting.isAnswered).toList();
    if (asked.length >= SenderRequest.maxWaiting) {
      // The owner may be the one who writes now, and whoever goes comes back
      // with their next message. Where many people write, the phone must not ask
      // about each of them.
      if (_clock.now().difference(asked.first.createdAt) < _betweenQuestions) {
        return;
      }
      _removeWhere((waiting) => identical(waiting, asked.first));
    }
    final stranger = _strangerOf(event, mayBeOwner: true, isAnswered: true);
    _waiting.add(stranger);
    // Regular writers take turns, and the phone must not go on about them.
    if (!stranger.wasAsked) _tellOwner(stranger);
    _save();
  }

  WaitingSender _strangerOf(
    MessageReceived event, {
    required bool mayBeOwner,
    bool isAnswered = false,
  }) {
    final MessageReceived(:chat, :sender) = event;
    final isGroup = chat.kind == ChatKind.group;
    String? shown(String? name) =>
        name == null ? null : label(name, _nameLength);
    return WaitingSender(
      id: newUuidHex(),
      senderId: isGroup ? chat.id : sender.id,
      aliases: isGroup ? const {} : sender.aliases,
      name: shown(isGroup ? chat.title : sender.name ?? sender.handle),
      handle: isGroup || sender.name == null ? null : shown(sender.handle),
      code: _newCode(),
      isGroup: isGroup,
      mayBeOwner: mayBeOwner,
      isAnswered: isAnswered,
      wasAsked:
          isAnswered && {sender.id, ...sender.aliases}.any(_asked.contains),
      preview: label(event.shownText, _previewLength),
      sentAt: event.at,
      createdAt: _clock.now(),
      chatId: chat.id,
      threadId: chat.threadId,
    );
  }

  /// Says that somebody waits. What they wrote is left for the app, where it is
  /// clear that a stranger wrote it.
  void _tellOwner(WaitingSender stranger) {
    if (stranger.mayBeOwner) _remember(_asked, stranger.ids);
    _runtime.host.notifier.show(_noticeAbout(stranger));
  }

  static void _remember(Set<String> people, Set<String> ids) {
    people.addAll(ids);
    while (people.length > _maxPeople) {
      people.remove(people.first);
    }
  }

  HostNotice _noticeAbout(WaitingSender stranger) => HostNotice(
    kind: NoticeKind.sender,
    id: _noticeOf(stranger),
    agentId: '',
    title: stranger.isAnswered
        ? _runtime.say('Is this you?')
        : stranger.name ?? stranger.senderId,
    body: stranger.isAnswered
        ? _runtime.say(
            'Somebody writes to your agent on {messenger}. If it is you, say '
            'so in the app: then it can remind you of things there and do '
            'everything else for you.',
            {'messenger': _name},
          )
        : stranger.isGroup
        ? _runtime.say(
            'The agent was mentioned in a new group on {messenger}.',
            {'messenger': _name},
          )
        : _runtime.say('Somebody new wrote to the agent on {messenger}.', {
            'messenger': _name,
          }),
  );

  static String _noticeOf(WaitingSender stranger) => 'sender:${stranger.id}';

  void _removeWhere(bool Function(WaitingSender stranger) test) =>
      _waiting.removeWhere((stranger) {
        final isOver = test(stranger);
        if (isOver) _runtime.host.notifier.dismiss(_noticeOf(stranger));
        return isOver;
      });

  static bool _mayReply(WaitingSender stranger, DateTime now) =>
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

  WaitingSender? _find(String requestId) => _waiting
      .where((stranger) => stranger.id == requestId && !_isExpired(stranger))
      .firstOrNull;

  /// Makes [sender] an owner, who came with the link that only the owner has.
  /// What was asked or said about them before is over. Nothing has changed when
  /// the configuration cannot be written.
  Future<void> recognize(SenderRef sender) async {
    await _runtime.config.patch({
      'channels': {channel: _withOwner(sender.id)},
    });
    final ids = {sender.id, ...sender.aliases};
    _removeWhere((waiting) => waiting.ids.any(ids.contains));
    _deniedUntil.removeWhere((id, _) => ids.contains(id));
    _others.removeAll(ids);
    _save();
  }

  /// The first words to somebody who has become an owner.
  String get welcome => _runtime.say(
    'Now I know that it is you. Ask me for reminders, your calendar '
    'and everything else here too.',
  );

  /// Lets them write from now on and says so, or keeps them silent for 30 days.
  /// Nothing is removed when the configuration cannot be written. Returns all ids
  /// of whoever it was about.
  ///
  /// [isOwner] is as in `ChannelHub.decide`. Whoever gets answers already goes on
  /// getting them, whatever is decided.
  Future<Set<String>> decide(
    String requestId, {
    required bool allow,
    bool? isOwner,
  }) async {
    final stranger = _find(requestId);
    if (stranger == null) return const {};
    final becomesOwner = allow && isOwner == true && !stranger.isGroup;
    if (becomesOwner || allow && !stranger.isAnswered) {
      await _runtime.config.patch({
        'channels': {
          channel: becomesOwner
              ? _withOwner(stranger.senderId)
              : _permissionFor(stranger),
        },
      });
    }
    if (isOwner == false || stranger.isAnswered && !becomesOwner) {
      _remember(_others, stranger.ids);
    }
    if (!allow && !stranger.isAnswered) {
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
    if (!allow || stranger.isAnswered && !becomesOwner) return stranger.ids;
    await _runtime.deliveries.enqueue(
      OutgoingMessage(
        target: DeliveryTarget(
          channel: channel,
          chatId: stranger.chatId,
          threadId: stranger.threadId,
        ),
        text: becomesOwner
            ? welcome
            : stranger.isGroup
            ? _runtime.say(
                'I can answer in this group now. Mention me when you need me.',
              )
            : _runtime.say('You can write to me now.'),
        isByApp: true,
      ),
    );
    return stranger.ids;
  }

  JsonMap _withOwner(String senderId) => {
    'owners': {..._listed('owners'), senderId}.toList(),
  };

  /// The people that the settings name under [key].
  Iterable<String> _listed(String key) =>
      (_runtime.config.snapshot.values
                  .object('channels')
                  ?.object(channel)
                  ?.list(key) ??
              const [])
          .map((id) => '$id');

  JsonMap _permissionFor(WaitingSender stranger) {
    if (stranger.isGroup) {
      return {
        'groups': {
          stranger.senderId: {'enabled': true, 'require_mention': true},
        },
      };
    }
    return {
      'allow_from': {..._listed('allow_from'), stranger.senderId}.toList(),
    };
  }

  /// Forgets requests the owner answered by changing the settings. Once they have
  /// said which account is theirs, nobody else is taken for them any more.
  void settle(ChannelRules rules) {
    final before = _waiting.length;
    var isChanged = false;
    if (rules.saysOwners) {
      isChanged = _asked.isNotEmpty;
      _asked.clear();
      for (final stranger in _waiting) {
        isChanged |= stranger.mayBeOwner;
        stranger.mayBeOwner = false;
      }
    }
    bool isAnswered(WaitingSender stranger) => rules.mayWrite(
      SenderRef(id: stranger.senderId, aliases: stranger.aliases),
    );
    _removeWhere(
      (stranger) => stranger.isGroup
          ? rules.groups.containsKey(stranger.senderId)
          : stranger.isAnswered
          ? rules.saysOwners ||
                rules.directPolicy != DirectPolicy.open && !isAnswered(stranger)
          : isAnswered(stranger),
    );
    if (isChanged || _waiting.length != before) _save();
  }

  /// For another account: nobody who waits has written to that one.
  void clear() {
    if (_isEmpty) return;
    _removeWhere((_) => true);
    _deniedUntil.clear();
    _others.clear();
    _asked.clear();
    _save();
  }

  bool get _isEmpty =>
      _waiting.isEmpty &&
      _deniedUntil.isEmpty &&
      _others.isEmpty &&
      _asked.isEmpty;

  void _save() {
    _runtime.storage.write(
      _key,
      _isEmpty
          ? null
          : canonicalJson({
              'waiting': [for (final stranger in _waiting) stranger.toJson()],
              'denied': _deniedUntil,
              if (_others.isNotEmpty) 'others': [..._others],
              if (_asked.isNotEmpty) 'asked': [..._asked],
            }),
    );
    _onChanged();
  }
}
