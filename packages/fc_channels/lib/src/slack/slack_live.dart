import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../shared/markdown_split.dart';
import 'slack_events.dart';
import 'slack_sender.dart';
import 'slack_text.dart';
import 'slack_writes.dart';

final _log = Logger('fc.channels.slack');

/// Previews and questions with buttons.
///
/// A preview is a message edited with `chat.update`. The streaming methods are
/// not used: they need a thread, and outside direct messages the ids of the
/// reader, so they cannot preview an ordinary message.
final class SlackLive {
  SlackLive(this._writes);

  static const _perRow = 25;

  final SlackWrites _writes;

  /// Last content of each preview, so that an unchanged one costs no request.
  final Map<String, String> _shown = {};

  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  }) async {
    final parts = splitMarkdown(withoutBroadcasts(text), slackMarkdownLimit);
    if (parts.isEmpty) return current;
    final content = parts.first;
    final key = '${target.chatId} $current';
    if (current != null && _shown[key] == content) return current;
    return _asProblem(() async {
      var ts = current;
      if (ts == null) {
        ts = await _writes.post(
          target.chatId,
          markdown: content,
          threadTs: target.threadId,
          cancel: cancel,
        );
      } else if (!await _writes.update(
        target.chatId,
        ts,
        markdown: content,
        cancel: cancel,
      )) {
        throw const ChannelProblem.passing('The preview is gone');
      }
      if (_shown.length >= 32) _shown.remove(_shown.keys.first);
      _shown['${target.chatId} $ts'] = content;
      return ts;
    });
  }

  /// Apps made from an older manifest may not add reactions, and then there is
  /// simply no mark.
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) async {
    try {
      await _writes.react(target.chatId, messageId, 'eyes', cancel: cancel);
    } on SlackWriteFailed catch (failure) {
      _log.fine('The message was not marked: ${failure.reason}');
    }
  }

  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  }) async {
    _shown.remove('${target.chatId} $preview');
    try {
      await _writes.delete(target.chatId, preview, cancel: cancel);
    } on SlackWriteFailed catch (failure) {
      _log.warning('Could not remove a preview: $failure');
    }
  }

  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  }) {
    final parts = splitMarkdown(withoutBroadcasts(text), slackMarkdownLimit);
    final question = parts.isEmpty ? '?' : parts.removeLast();
    final blocks = <JsonMap>[
      {'type': 'markdown', 'text': question},
      for (var from = 0; from < buttons.length; from += _perRow)
        {
          'type': 'actions',
          'elements': [
            for (var i = from; i < buttons.length && i < from + _perRow; i++)
              {
                'type': 'button',
                'action_id': '$slackActionPrefix$i',
                'text': {
                  'type': 'plain_text',
                  'text': _cut(buttons[i].label, 75),
                },
                'value': buttons[i].value,
                'style': ?switch (buttons[i].style) {
                  ButtonStyle.plain => null,
                  ButtonStyle.positive => 'primary',
                  ButtonStyle.destructive => 'danger',
                },
              },
          ],
        },
    ];
    return _asProblem(() async {
      for (final part in parts) {
        await _writes.post(
          target.chatId,
          markdown: part,
          threadTs: target.threadId,
          cancel: cancel,
        );
      }
      return _writes.post(
        target.chatId,
        text: _cut(question, 3000),
        blocks: blocks,
        threadTs: target.threadId,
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
    final parts = splitMarkdown(withoutBroadcasts(text), slackMarkdownLimit);
    // The buttons are under the last part, and the outcome is at the end.
    final outcome = parts.isEmpty ? '-' : parts.last;
    final isClosed = await _asProblem(
      () => _writes.update(
        target.chatId,
        messageId,
        text: _cut(outcome, 3000),
        blocks: [
          {'type': 'markdown', 'text': outcome},
        ],
        cancel: cancel,
      ),
    );
    if (!isClosed) _log.info('A question could not be closed');
  }

  static Future<T> _asProblem<T>(Future<T> Function() write) async {
    try {
      return await write();
    } on SlackWriteFailed catch (failure) {
      final outcome = failure.outcome;
      throw ChannelProblem.passing(
        failure.reason,
        retryAfter: outcome is SendDeferred ? outcome.retryAfter : null,
      );
    }
  }

  static String _cut(String text, int length) => text.runes.length <= length
      ? text
      : '${String.fromCharCodes(text.runes.take(length - 1))}…';
}
