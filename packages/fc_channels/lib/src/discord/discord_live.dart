import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import '../shared/markdown_split.dart';
import 'discord_api.dart';
import 'discord_sender.dart';
import 'discord_writes.dart';

final _log = Logger('fc.channels.discord');

/// What happens while an answer is being worked on: previews, the typing sign
/// and questions with buttons.
final class DiscordLive {
  DiscordLive(this._api, this._writes);

  static const _maxRows = 5;
  static const _perRow = 5;

  final DiscordApi _api;
  final DiscordWrites _writes;

  /// Last content of each preview, so that an unchanged one costs no request.
  final Map<String, String> _shown = {};

  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  }) async {
    final parts = splitMarkdown(text, discordMessageLimit);
    if (parts.isEmpty) return current;
    // A longer answer is split when it is sent; the preview keeps the start.
    final content = parts.first;
    if (current != null && _shown[current] == content) return current;
    final channel = target.threadId ?? target.chatId;
    return _asProblem(() async {
      var id = current;
      if (id == null) {
        id =
            await _writes.answerCommand(
              channel,
              target.replyTo,
              content,
              cancel: cancel,
            ) ??
            await _writes.post(
              channel,
              content,
              replyTo: target.replyTo,
              cancel: cancel,
            );
      } else if (!await _writes.edit(channel, id, content, cancel: cancel)) {
        throw const ChannelProblem.passing('The preview is gone');
      }
      // Only previews of running turns are worth remembering.
      if (_shown.length >= 32) _shown.remove(_shown.keys.first);
      _shown[id] = content;
      return id;
    });
  }

  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  }) async {
    _shown.remove(preview);
    try {
      await _writes.delete(
        target.threadId ?? target.chatId,
        preview,
        cancel: cancel,
      );
    } on DiscordWriteFailed catch (failure) {
      _log.warning('Could not remove a preview: $failure');
    }
  }

  /// Discord shows it for ten seconds. A missed one is not worth waiting for.
  Future<void> showTyping(
    DeliveryTarget target, {
    required CancelToken cancel,
  }) async {
    try {
      await _api.call(
        'POST',
        ['channels', target.threadId ?? target.chatId, 'typing'],
        maxWait: Duration.zero,
        // The answer waits behind it.
        timeout: const Duration(seconds: 5),
        cancel: cancel,
      );
    } on ServiceUnreachable catch (error) {
      _log.fine('No typing sign: ${error.reason}');
    } on DiscordRateLimited catch (error) {
      _log.fine('No typing sign: $error');
    }
  }

  /// A command has no message to mark. The permission to add reactions may be
  /// missing in a server, and then there is simply no mark.
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) async {
    if (messageId.startsWith('interaction:')) return;
    try {
      await _api.call(
        'PUT',
        [
          'channels',
          target.threadId ?? target.chatId,
          'messages',
          messageId,
          'reactions',
          '\u{1F440}',
          '@me',
        ],
        maxWait: Duration.zero,
        // The answer waits behind it.
        timeout: const Duration(seconds: 5),
        cancel: cancel,
      );
    } on ServiceUnreachable catch (error) {
      _log.fine('The message was not marked: ${error.reason}');
    } on DiscordRateLimited catch (error) {
      _log.fine('The message was not marked: $error');
    }
  }

  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  }) async {
    if (buttons.length > _maxRows * _perRow) {
      throw const ChannelProblem.passing('Too many buttons for Discord');
    }
    final channel = target.threadId ?? target.chatId;
    final parts = splitMarkdown(text, discordMessageLimit);
    final question = parts.isEmpty ? '?' : parts.removeLast();
    final rows = [
      for (var from = 0; from < buttons.length; from += _perRow)
        {
          'type': 1,
          'components': [
            for (final button in buttons.skip(from).take(_perRow))
              {
                'type': 2,
                'style': switch (button.style) {
                  ButtonStyle.plain => 2,
                  ButtonStyle.positive => 3,
                  ButtonStyle.destructive => 4,
                },
                'label': _cut(button.label, 80),
                'custom_id': button.value,
              },
          ],
        },
    ];
    return _asProblem(() async {
      for (final part in parts) {
        await _writes.post(channel, part, cancel: cancel);
      }
      return await _writes.answerCommand(
            channel,
            target.replyTo,
            question,
            components: rows,
            cancel: cancel,
          ) ??
          await _writes.post(
            channel,
            question,
            replyTo: target.replyTo,
            components: rows,
            cancel: cancel,
          );
    });
  }

  Future<void> closeQuestion(
    DeliveryTarget target,
    String messageId,
    String text, {
    required CancelToken cancel,
  }) async {
    final parts = splitMarkdown(text, discordMessageLimit);
    final isClosed = await _asProblem(
      () => _writes.edit(
        target.threadId ?? target.chatId,
        messageId,
        // The buttons are under the last part, and the outcome is at the end.
        parts.isEmpty ? '-' : parts.last,
        components: const [],
        cancel: cancel,
      ),
    );
    if (!isClosed) _log.info('A question could not be closed');
  }

  static Future<T> _asProblem<T>(Future<T> Function() write) async {
    try {
      return await write();
    } on DiscordWriteFailed catch (failure) {
      throw switch (failure.outcome) {
        SendDeferred(:final retryAfter) => ChannelProblem.passing(
          failure.reason,
          retryAfter: retryAfter,
        ),
        _ => ChannelProblem.passing(failure.reason),
      };
    }
  }

  /// By code points, so that an emoji is not cut in half.
  static String _cut(String text, int length) => text.runes.length <= length
      ? text
      : '${String.fromCharCodes(text.runes.take(length - 1))}…';
}
