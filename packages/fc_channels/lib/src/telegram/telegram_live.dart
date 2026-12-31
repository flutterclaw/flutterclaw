import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import '../shared/rich_text.dart';
import 'telegram_api.dart';
import 'telegram_entities.dart';
import 'telegram_requests.dart';

final _log = Logger('fc.channels.telegram');

/// Telegram allows about 20 messages a minute in a group, edits included.
const _groupEditInterval = Duration(seconds: 3);

/// What is shown while an answer is written or a question is open: previews,
/// typing and buttons.
final class TelegramLive {
  TelegramLive({
    required this._requests,
    required this._clock,
    required this._random,
  });

  final TelegramRequests _requests;
  final Clock _clock;
  final Random _random;

  /// When each preview message of a group was last changed.
  final Map<String, Duration> _editedAt = {};

  /// The groups that have topics, as far as something came from them.
  final Set<String> _withTopics = {};

  void noteTopics(String chatId, {required bool has}) =>
      has ? _withTopics.add(chatId) : _withTopics.remove(chatId);

  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  }) async {
    final parts = _requests.split(text);
    final chat = int.tryParse(target.chatId);
    try {
      if (chat != null && chat > 0) {
        final id = current != null && current.startsWith('d:')
            ? int.parse(current.substring(2))
            : 1 + _random.nextInt(0x7ffffffe);
        // The newest part is what the user is waiting for. No text shows
        // "Thinking…".
        final shown = parts.isEmpty ? const RichText('') : parts.last;
        await _draft(target, id, shown, cancel);
        return 'd:$id';
      }
      if (parts.isEmpty) return current;
      // The first part, because this message is edited into it at the end.
      final shown = parts.first;
      if (current == null) {
        final sent = await _requests.must('sendMessage', {
          ..._requests.chat(target),
          ..._requests.text(shown),
          ..._requests.reply(target),
        }, cancel);
        final id = 'm:${sent.object.integer('message_id')}';
        if (_editedAt.length >= 32) _editedAt.remove(_editedAt.keys.first);
        _editedAt[id] = _clock.elapsed();
        return id;
      }
      final last = _editedAt[current];
      if (last != null && _clock.elapsed() - last < _groupEditInterval) {
        return current;
      }
      _editedAt[current] = _clock.elapsed();
      await _requests.edit(
        target,
        current.substring(2),
        _requests.text(shown),
        cancel,
      );
      return current;
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        error.reason,
        fault: ChannelFault.unreachable,
      );
    }
  }

  /// A frame of a draft may be lost: the next one has all of it. So a refused
  /// one is tried without formatting, which half-written text can break, and
  /// one that comes too soon is left out.
  Future<void> _draft(
    DeliveryTarget target,
    int id,
    RichText shown,
    CancelToken cancel,
  ) async {
    Future<TelegramReply> frame({required bool isPlain}) =>
        _requests.call('sendMessageDraft', {
          ..._requests.chat(target),
          'draft_id': id,
          'text': shown.text,
          if (!isPlain) 'entities': telegramEntities(shown),
          'can_stop': true,
        }, cancel);
    var reply = await frame(isPlain: false);
    if (reply is TelegramError && reply.problem.retryAfter == null) {
      reply = await frame(isPlain: true);
    }
    if (reply is TelegramError && reply.problem.retryAfter == null) {
      throw reply.problem;
    }
  }

  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  }) async {
    _editedAt.remove(preview);
    // A draft disappears by itself.
    if (!preview.startsWith('m:')) return;
    try {
      await _requests.must('deleteMessage', {
        'chat_id': _requests.chatId(target.chatId),
        'message_id': int.tryParse(preview.substring(2)),
      }, cancel);
    } on ChannelProblem catch (problem) {
      _log.info('A preview could not be removed: ${problem.message}');
    } on ServiceUnreachable catch (error) {
      _log.info('A preview could not be removed: ${error.reason}');
    }
  }

  Future<void> showTyping(
    DeliveryTarget target, {
    required CancelToken cancel,
  }) async {
    // Unlike messages, this has to name the General topic.
    final thread =
        target.threadId ??
        (_withTopics.contains(target.chatId) ? generalTopic : '');
    try {
      final reply = await _requests.call(
        'sendChatAction',
        {
          'chat_id': _requests.chatId(target.chatId),
          'message_thread_id': int.tryParse(thread),
          'action': 'typing',
        },
        cancel,
        // The answer waits behind it.
        timeout: const Duration(seconds: 5),
      );
      if (reply is TelegramError) {
        _log.fine('Typing was not shown: ${reply.description}');
      }
    } on ServiceUnreachable catch (error) {
      _log.fine('Typing was not shown: ${error.reason}');
    }
  }

  /// The eyes are among the reactions every bot may set.
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) async {
    final id = int.tryParse(messageId);
    if (id == null) return;
    try {
      final reply = await _requests.call(
        'setMessageReaction',
        {
          'chat_id': _requests.chatId(target.chatId),
          'message_id': id,
          'reaction': [
            {'type': 'emoji', 'emoji': '\u{1F440}'},
          ],
        },
        cancel,
        // The answer waits behind it.
        timeout: const Duration(seconds: 5),
      );
      if (reply is TelegramError) {
        _log.fine('The message was not marked: ${reply.description}');
      }
    } on ServiceUnreachable catch (error) {
      _log.fine('The message was not marked: ${error.reason}');
    }
  }

  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  }) async {
    final parts = _requests.split(text);
    if (parts.isEmpty) parts.add(const RichText('?'));
    try {
      String? id;
      for (var i = 0; i < parts.length; i++) {
        final sent = await _requests.must('sendMessage', {
          ..._requests.chat(target),
          ..._requests.text(parts[i]),
          if (i == 0) ..._requests.reply(target),
          if (i == parts.length - 1)
            'reply_markup': {'inline_keyboard': _keyboard(buttons)},
        }, cancel);
        id = '${sent.object.integer('message_id')}';
      }
      return id!;
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        error.reason,
        fault: ChannelFault.unreachable,
      );
    }
  }

  Future<void> closeQuestion(
    DeliveryTarget target,
    String messageId,
    String text, {
    required CancelToken cancel,
  }) async {
    final parts = _requests.split(text);
    try {
      await _requests.edit(target, messageId, {
        // The message with the buttons is the last one, and the outcome stands
        // at the end of the text.
        ..._requests.text(parts.isEmpty ? const RichText('✓') : parts.last),
        'reply_markup': {'inline_keyboard': <Object?>[]},
      }, cancel);
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        error.reason,
        fault: ChannelFault.unreachable,
      );
    }
  }

  List<List<JsonMap>> _keyboard(List<ChannelButton> buttons) {
    final rows = <List<JsonMap>>[];
    var short = false;
    for (final button in buttons) {
      final fits = button.label.length <= 16;
      final made = {
        'text': button.label,
        'callback_data': button.value,
        if (button.style == ButtonStyle.positive) 'style': 'success',
        if (button.style == ButtonStyle.destructive) 'style': 'danger',
      };
      if (fits && short && rows.last.length < 2) {
        rows.last.add(made);
      } else {
        rows.add([made]);
      }
      short = fits;
    }
    return rows;
  }
}
