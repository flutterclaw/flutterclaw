import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import '../adapter/thread_history.dart';
import '../shared/seen_places.dart';
import 'discord_api.dart';
import 'discord_directory.dart';
import 'discord_events.dart';

/// Reads what was written in Discord before, for which the bot asks for the
/// right when it is added to a server.
final class DiscordHistory {
  const DiscordHistory(this._api, this._directory, this._events);

  /// The first message of a thread, which is a copy of one in its channel.
  static const _starter = 21;

  /// A forum and a gallery: channels that hold nothing but threads.
  static const _forums = {15, 16};

  final DiscordApi _api;
  final DiscordDirectory _directory;
  final DiscordEvents _events;

  /// See [ReadsThreads.earlierThan].
  Future<List<EarlierMessage>> earlierThan(
    MessageReceived message, {
    required String botId,
    required CancelToken cancel,
  }) async {
    final ChatRef(id: parent, threadId: thread) = message.chat;
    if (thread == null) return const [];
    final found = await _messages(thread, {
      'before': message.id,
      'limit': '50',
    }, cancel);
    final hasFirst = found.any(
      (it) => it.integer('type') == _starter || it.str('id') == thread,
    );
    if (!hasFirst) {
      // The thread is long, or hangs on no message.
      final type = (await _directory.channel(parent, cancel))?.type;
      final holder = _forums.contains(type) ? thread : parent;
      final first = await _message(holder, thread, cancel);
      if (first != null) found.insert(0, first);
    }
    return [
      for (final json in found)
        ?await _events.earlier(
          json.integer('type') == _starter
              ? json.object('referenced_message') ?? const {}
              : json,
          botId: botId,
          cancel: cancel,
        ),
    ];
  }

  /// What was written in [places] since they were read, in its order, like the
  /// data of a `MESSAGE_CREATE`.
  Future<List<JsonMap>> missed(
    SeenPlaces places, {
    required int most,
    required DateTime now,
    required CancelToken cancel,
  }) async => [
    for (final (place, json) in await places.missed(
      (place, cancel) => _messages(place.thread ?? place.chat, {
        'after': newerOf(place.last, _idAt(place.earliest(now))),
        'limit': '100',
      }, cancel),
      most: most,
      cancel: cancel,
    ))
      {...json, 'guild_id': ?place.server},
  ];

  /// The smallest id a message of [time] can have.
  static String _idAt(DateTime time) =>
      '${(time.millisecondsSinceEpoch - discordEpoch) << 22}';

  /// Oldest first.
  Future<List<JsonMap>> _messages(
    String channel,
    Map<String, String> query,
    CancelToken cancel,
  ) async {
    final reply = await _get(['channels', channel, 'messages'], cancel, query);
    if (!reply.isOk) {
      throw ChannelProblem.passing('Discord answered HTTP ${reply.status}');
    }
    final found = [
      if (jsonDecode(reply.text) case final List<Object?> all)
        for (final it in all)
          if (it is JsonMap) it,
    ];
    return found..sort((a, b) => _numberOf(a).compareTo(_numberOf(b)));
  }

  /// Null when it is not there or not for the bot.
  Future<JsonMap?> _message(
    String channel,
    String id,
    CancelToken cancel,
  ) async {
    final reply = await _get(['channels', channel, 'messages', id], cancel);
    return reply.isOk && reply.json.str('id') == id ? reply.json : null;
  }

  Future<ServiceReply> _get(
    List<String> segments,
    CancelToken cancel, [
    Map<String, String>? query,
  ]) async {
    try {
      return await _api.call(
        'GET',
        segments,
        query: query,
        maxWait: Duration.zero,
        cancel: cancel,
      );
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Discord is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    } on DiscordRateLimited catch (error) {
      throw ChannelProblem.passing(
        '$error',
        fault: ChannelFault.rateLimited,
        retryAfter: error.retryAfter,
      );
    }
  }

  static int _numberOf(JsonMap message) =>
      int.tryParse(message.str('id') ?? '') ?? 0;
}
