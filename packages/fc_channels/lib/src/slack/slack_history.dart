import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import '../adapter/thread_history.dart';
import 'slack_api.dart';
import 'slack_events.dart';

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
