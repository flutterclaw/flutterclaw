import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';

final Logger _log = Logger('fc.channels.missed');

/// A chat, channel or thread in which somebody wrote to the agent, and how far
/// it is read.
@immutable
final class SeenPlace {
  const SeenPlace({
    required this.chat,
    required this.last,
    required this.isDirect,
    this.thread,
    this.server,
  });

  final String chat;
  final String? thread;

  /// The server of Discord, which a message does not name when it is fetched.
  final String? server;
  final bool isDirect;

  /// The id of the newest message of which nothing is missing on disk.
  final String last;

  /// Older messages are not answered any more, so they are not fetched.
  DateTime earliest(DateTime now) =>
      now.subtract(isDirect ? oldestDirectMessage : oldestGroupMessage);

  JsonMap toJson() => {
    'chat': chat,
    'thread': ?thread,
    'server': ?server,
    if (isDirect) 'direct': true,
    'last': last,
  };

  static SeenPlace? _of(JsonMap json) =>
      switch ((json.str('chat'), json.str('last'))) {
        (final chat?, final last?) => SeenPlace(
          chat: chat,
          last: last,
          thread: json.str('thread'),
          server: json.str('server'),
          isDirect: json.flag('direct'),
        ),
        _ => null,
      };
}

/// Remembers how far each place is read, for messengers that keep their messages
/// but do not bring again what came while the phone was not connected.
///
/// Use one for each connection.
final class SeenPlaces {
  SeenPlaces(this._link, this._standingOf, {this._answersInThreads = false}) {
    final json = tryDecodeJsonObject(_link.recall(_key) ?? '');
    for (final place in json?.objects('places') ?? const <JsonMap>[]) {
      if (SeenPlace._of(place) case final it?) {
        _places[(it.chat, it.thread)] = it;
      }
    }
  }

  static const String _key = 'seen_places';
  static const int _most = 20;

  /// What came meanwhile is not worth a longer wait, because new messages wait
  /// behind it.
  static const Duration _patience = Duration(seconds: 8);

  final ChannelLink _link;
  final Standing Function(ChatRef chat, SenderRef? sender) _standingOf;

  /// Whether the agent answers in a thread below what is addressed to it. Then
  /// people go on there, where nothing was written yet.
  final bool _answersInThreads;

  /// The one that was used last is at the end.
  final Map<(String, String?), SeenPlace> _places = {};

  /// Ids that are not stored yet, and the newest one that is.
  final Map<(String, String?), SplayTreeSet<String>> _open = {};
  final Map<(String, String?), String> _stored = {};

  /// Places that were not read since this began. What came there before may still
  /// be missing, so they do not count as read any further.
  final Set<(String, String?)> _unread = {};

  bool get isEmpty => _places.isEmpty;

  /// Notes that [message] is being handed over. Call the result when it is
  /// stored: with several at once, a place counts as read up to the newest only
  /// when none is left.
  void Function() _arrived(MessageReceived message, {String? server}) {
    final MessageReceived(:chat, :sender, messageId: id) = message;
    final standing = _standingOf(chat, sender);
    final isWanted =
        standing == Standing.letIn ||
        standing == Standing.asked && message.isForUs;
    if (id == null || !isWanted) return () {};
    final key = (chat.id, chat.threadId);
    final open = _open.putIfAbsent(key, () => SplayTreeSet(compareMessageIds))
      ..add(id);
    return () {
      open.remove(id);
      final newest = [id, ?_stored[key], ?_places[key]?.last].reduce(newerOf);
      _stored[key] = newest;
      if (open.isNotEmpty) return;
      final last = _unread.contains(key) ? _places[key]?.last : null;
      _places
        ..remove(key)
        ..[key] = SeenPlace(
          chat: chat.id,
          thread: chat.threadId,
          server: server,
          isDirect: chat.kind != ChatKind.group,
          last: last ?? newest,
        );
      if (_answersInThreads &&
          message.isForUs &&
          chat.kind == ChatKind.group &&
          chat.threadId == null) {
        _places.putIfAbsent(
          (chat.id, id),
          () => SeenPlace(
            chat: chat.id,
            thread: id,
            server: server,
            isDirect: false,
            last: id,
          ),
        );
      }
      while (_places.length > _most) {
        _places.remove(_places.keys.first);
      }
      _link.remember(
        _key,
        jsonEncode({
          'places': [for (final place in _places.values) place.toJson()],
        }),
      );
    };
  }

  /// Hands [message] over and notes that it is read once it is stored.
  Future<void> hand(MessageReceived message, {String? server}) async {
    final stored = _arrived(message, server: server);
    await _link.receive(message);
    stored();
  }

  /// What [fetch] finds in the [most] places that matter most, each in the order
  /// in which it was written: direct chats first, then what was used last. A
  /// place that cannot be read now is left out.
  Future<List<(SeenPlace, JsonMap)>> missed(
    Future<List<JsonMap>> Function(SeenPlace place, CancelToken cancel) fetch, {
    required int most,
    required CancelToken cancel,
  }) async {
    if (_places.isEmpty) return const [];
    _unread.addAll(_places.keys);
    final latest = _places.values.toList().reversed;
    final places = [
      ...latest.where((place) => place.isDirect),
      ...latest.where((place) => !place.isDirect),
    ].take(most);
    final asking = cancel.child();
    final timer = Timer(_patience, () => asking.cancel('too slow'));
    try {
      final found = await Future.wait([
        for (final place in places)
          () async {
            try {
              final messages = await fetch(place, asking);
              _unread.remove((place.chat, place.thread));
              return [for (final json in messages) (place, json)];
            } on ChannelProblem catch (problem) {
              _log.info('What came meanwhile was not read: $problem');
            } on CancelledException {
              cancel.throwIfCancelled();
              _log.info('What came meanwhile was not read in time');
            }
            return const <(SeenPlace, JsonMap)>[];
          }(),
      ]);
      return [for (final messages in found) ...messages];
    } finally {
      timer.cancel();
      asking.dispose();
    }
  }
}

/// Both messengers count upwards: Discord with a number that can get another
/// digit, Slack with the time.
int compareMessageIds(String a, String b) =>
    a.length == b.length ? a.compareTo(b) : a.length.compareTo(b.length);

String newerOf(String a, String b) => compareMessageIds(a, b) < 0 ? b : a;
