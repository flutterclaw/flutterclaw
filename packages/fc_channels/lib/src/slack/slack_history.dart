import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show CommandInfo;
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import '../adapter/thread_history.dart';
import '../shared/seen_places.dart';
import 'slack_api.dart';
import 'slack_events.dart';

final Logger _log = Logger('fc.channels.slack');

/// Reads what was written in Slack before, which the manifest allows with its
/// `*:history` scopes.
final class SlackHistory {
  const SlackHistory(this._api, this._events);

  final SlackApi _api;
  final SlackEvents _events;

  /// See [ReadsThreads.earlierThan].
  Future<List<EarlierMessage>> earlierThan(
    MessageReceived message, {
    required SlackIdentity me,
    required CancelToken cancel,
  }) async {
    final thread = message.chat.threadId;
    if (thread == null) return const [];
    final channel = message.chat.id;
    final before = message.messageId;
    final found = await _messages('conversations.replies', {
      'channel': channel,
      'ts': thread,
      'latest': ?before,
      'limit': '200',
    }, cancel);
    return [
      // Together, because each can ask for a name.
      for (final it in await Future.wait([
        for (final json in found)
          if (json.str('ts') != before)
            _events.earlier(
              {...json, 'channel': channel},
              me: me,
              cancel: cancel,
            ),
      ]))
        ?it,
    ];
  }

  /// What was written in [places] since they were read, in its order. [commands]
  /// are those that can be meant in a thread.
  Future<List<MessageReceived>> missed(
    SeenPlaces places, {
    required SlackIdentity me,
    required List<CommandInfo> Function() commands,
    required int most,
    required DateTime now,
    required CancelToken cancel,
  }) async {
    final found = await places.missed(
      (place, cancel) => since(place, now: now, cancel: cancel),
      most: most,
      cancel: cancel,
    );
    final events = <MessageReceived>[];
    for (final (_, json) in found) {
      try {
        if (await _events.message(
              json,
              me: me,
              commands: commands,
              cancel: cancel,
            )
            case final event?) {
          events.add(event);
        }
      } on CancelledException {
        rethrow;
      } on Object catch (error, stack) {
        // It would fail the same way at every start.
        _log.severe('A message could not be read', error.runtimeType, stack);
      }
    }
    return events;
  }

  /// The events that [place] has had since it was read, oldest first.
  Future<List<JsonMap>> since(
    SeenPlace place, {
    required DateTime now,
    required CancelToken cancel,
  }) async {
    final earliest = place.earliest(now).millisecondsSinceEpoch ~/ 1000;
    final after = newerOf(place.last, '$earliest.000000');
    final found = await _messages(
      place.thread == null ? 'conversations.history' : 'conversations.replies',
      {
        'channel': place.chat,
        'ts': ?place.thread,
        'oldest': after,
        'limit': '100',
      },
      cancel,
    );
    return [
      for (final json in found)
        // The first message of a thread comes with every answer.
        if (json.str('ts') case final ts?
            when ts != after && newerOf(ts, after) == ts)
          {...json, 'channel': place.chat},
    ]..sort((a, b) => compareMessageIds(a.str('ts')!, b.str('ts')!));
  }

  Future<List<JsonMap>> _messages(
    String method,
    Map<String, Object?> arguments,
    CancelToken cancel,
  ) async {
    try {
      final reply = await _api.call(
        method,
        arguments: arguments,
        maxWait: Duration.zero,
        cancel: cancel,
      );
      return reply.json.objects('messages');
    } on SlackError catch (error) {
      throw error.toProblem();
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Slack is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    }
  }
}
