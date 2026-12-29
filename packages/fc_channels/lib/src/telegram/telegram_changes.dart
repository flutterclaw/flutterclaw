import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/service_client.dart';
import '../shared/send_trouble.dart';
import '../shared/signs.dart';
import 'telegram_api.dart';
import 'telegram_outbound.dart';
import 'telegram_requests.dart';

/// The reactions a bot may set. A chat can allow fewer of them.
const _signs = [
  '❤', '👍', '👎', '🔥', '🥰', '👏', '😁', '🤔', '🤯', '😱', '🤬', '😢', '🎉',
  '🤩',
  '🤮',
  '💩',
  '🙏',
  '👌',
  '🕊',
  '🤡',
  '🥱',
  '🥴',
  '😍',
  '🐳',
  '❤‍🔥',
  '🌚',
  '🌭', '💯', '🤣', '⚡', '🍌', '🏆', '💔', '🤨', '😐', '🍓', '🍾', '💋', '🖕',
  '😈',
  '😴',
  '😭',
  '🤓',
  '👻',
  '👨‍💻',
  '👀',
  '🎃',
  '🙈',
  '😇',
  '😨',
  '🤝',
  '✍',
  '🤗', '🫡', '🎅', '🎄', '☃', '💅', '🤪', '🗿', '🆒', '💘', '🙉', '🦄', '😘',
  '💊', '🙊', '😎', '👾', '🤷‍♂', '🤷', '🤷‍♀', '😡', //
];

/// Reactions, corrections and deletions. Doing one of them twice changes nothing,
/// so whatever is lost on the way can be tried again.
final class TelegramChanges {
  TelegramChanges({required this._requests, required this._phrases});

  final TelegramRequests _requests;
  final PhrasesNow _phrases;

  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) async {
    final change = message.change!;
    final ids = [for (final id in change.ids) ?int.tryParse(id)];
    if (ids.length != change.ids.length || ids.isEmpty) {
      return SendRefused(_why(SendTrouble.notThere));
    }
    final chat = {'chat_id': _requests.chatId(message.target.chatId)};
    switch (change.act) {
      case MessageAct.react:
        final sign = change.sign.isEmpty ? '' : _signOf(change.sign);
        if (sign == null) {
          return SendRefused(
            SendTrouble.otherSigns.words(_phrases(), details: _signs.join(' ')),
          );
        }
        final failure = await _attempt('setMessageReaction', {
          ...chat,
          'message_id': ids.single,
          'reaction': [
            if (sign.isNotEmpty) {'type': 'emoji', 'emoji': sign},
          ],
        }, cancel);
        return failure ?? SendSucceeded([if (sign.isNotEmpty) sign]);
      case MessageAct.edit:
        final parts = _requests.split(message.text);
        if (parts.length != 1) {
          return SendRefused(
            _why(parts.isEmpty ? SendTrouble.empty : SendTrouble.tooLongForOne),
          );
        }
        final failure = await _attempt(
          'editMessageText',
          {...chat, 'message_id': ids.single, ..._requests.text(parts.single)},
          cancel,
          done: 'not modified',
        );
        return failure ?? SendSucceeded(change.ids);
      case MessageAct.delete:
        for (final id in ids) {
          final failure = await _attempt(
            'deleteMessage',
            {...chat, 'message_id': id},
            cancel,
            done: 'message to delete not found',
          );
          if (failure != null) return failure;
        }
        return SendSucceeded(change.ids);
    }
  }

  /// Null when it worked, or when Telegram says [done]: it is so already.
  Future<SendOutcome?> _attempt(
    String method,
    JsonMap params,
    CancelToken cancel, {
    String? done,
  }) async {
    if (cancel.isCancelled) return SendDeferred(_why(SendTrouble.interrupted));
    try {
      var reply = await _requests.call(method, params, cancel);
      if (params['entities'] != null && refusesEntities(reply)) {
        reply = await _requests.call(method, {
          ...params,
          'entities': null,
        }, cancel);
      }
      if (reply is! TelegramError) return null;
      if (done != null && reply.saysAny([done])) return null;
      if (reply.saysAny(const [
        "message can't be",
        'message to edit not found',
        'message to react not found',
        'message_id_invalid',
      ])) {
        return SendRefused(_why(SendTrouble.tooLate));
      }
      return outcomeOfError(reply, _phrases(), lost: SendDeferred.new);
    } on ServiceUnreachable {
      return SendDeferred(_why(SendTrouble.unreachable));
    } on CancelledException {
      return SendDeferred(_why(SendTrouble.interrupted));
    }
  }

  String _why(SendTrouble trouble) => trouble.words(_phrases());

  static String? _signOf(String sign) =>
      [plainSign(sign), nearSign(sign)].where(_signs.contains).firstOrNull;
}
