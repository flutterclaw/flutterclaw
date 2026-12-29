import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/service_client.dart';
import '../shared/markdown.dart';
import '../shared/send_trouble.dart';
import '../shared/signs.dart';
import '../shared/split.dart';
import '../shared/written_out.dart';
import 'signal_api.dart';
import 'signal_memory.dart';
import 'signal_outbound.dart';
import 'signal_styles.dart';

/// Reactions, corrections and deletions. Doing one of them twice changes nothing.
final class SignalChanges {
  SignalChanges({
    required this._api,
    required this._memory,
    required this._clock,
    required this._phrases,
    required this._outbound,
  });

  /// The apps of Signal ignore what comes later, without a word.
  static const Duration _window = Duration(hours: 24);

  final SignalApi _api;
  final SignalMemory _memory;
  final Clock _clock;
  final PhrasesNow _phrases;
  final SignalOutbound _outbound;

  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) async {
    _memory.lastActivity = _clock.elapsed();
    final change = message.change!;
    final isReaction = change.act == MessageAct.react;
    final at = change.at;
    if (!isReaction && at != null && _clock.now().difference(at) >= _window) {
      return _refused(SendTrouble.tooLate);
    }
    final chat = message.target.chatId;
    switch (change.act) {
      case MessageAct.react:
        // A message of Signal is named by its time and its author.
        final [time, ...author] = change.ids.single.split(':');
        final timestamp = int.tryParse(time);
        if (timestamp == null || author.isEmpty) {
          return _refused(SendTrouble.notThere);
        }
        final sign = change.sign.trim();
        if (sign.isNotEmpty && !isEmoji(sign)) {
          return SendRefused(
            SendTrouble.otherSigns.words(_phrases(), details: someEmoji),
          );
        }
        final failure = await _request(
          chat,
          sign.isEmpty ? 'DELETE' : 'POST',
          ['v1', 'reactions', _api.number],
          {
            'recipient': chat,
            'reaction': sign.isEmpty ? change.previous ?? seenSign : sign,
            'target_author': author.join(':'),
            'timestamp': timestamp,
          },
          cancel,
        );
        return failure ?? SendSucceeded([if (sign.isNotEmpty) sign]);
      case MessageAct.edit:
        final timestamp = int.tryParse(change.ids.single);
        if (timestamp == null) return _refused(SendTrouble.notThere);
        final parts = splitRichText(
          writtenOut(parseMarkdown(message.text)),
          limit: signalMaxText,
        );
        if (parts.length != 1) {
          return _refused(
            parts.isEmpty ? SendTrouble.empty : SendTrouble.tooLongForOne,
          );
        }
        final failure = await _request(
          chat,
          'POST',
          ['v2', 'send'],
          {
            'number': _api.number,
            'recipients': [chat],
            'message': signalMarkup(parts.single),
            'text_mode': 'styled',
            'edit_timestamp': timestamp,
          },
          cancel,
        );
        return failure ?? SendSucceeded(change.ids);
      case MessageAct.delete:
        for (final id in change.ids) {
          final timestamp = int.tryParse(id);
          if (timestamp == null) return _refused(SendTrouble.notThere);
          final failure = await _request(
            chat,
            'DELETE',
            ['v1', 'remote-delete', _api.number],
            {'recipient': chat, 'timestamp': timestamp},
            cancel,
          );
          if (failure != null) return failure;
        }
        return SendSucceeded(change.ids);
    }
  }

  /// Null when it worked.
  Future<SendOutcome?> _request(
    String chat,
    String method,
    List<String> path,
    JsonMap body,
    CancelToken cancel,
  ) async {
    if (cancel.isCancelled) return _deferred(SendTrouble.interrupted);
    try {
      final reply = await _api.request(
        method,
        path,
        json: body,
        // In the normal mode the server waits for a receive to finish first.
        timeout: const Duration(minutes: 3),
        cancel: cancel,
      );
      return reply.isOk
          ? _outbound.undelivered(resultsOf(reply), chat)
          : _outbound.refusal(reply);
    } on ServiceUnreachable {
      return _deferred(SendTrouble.unreachable);
    } on CancelledException {
      return _deferred(SendTrouble.interrupted);
    }
  }

  SendRefused _refused(SendTrouble trouble) =>
      SendRefused(trouble.words(_phrases()));

  SendDeferred _deferred(SendTrouble trouble) =>
      SendDeferred(trouble.words(_phrases()));
}
