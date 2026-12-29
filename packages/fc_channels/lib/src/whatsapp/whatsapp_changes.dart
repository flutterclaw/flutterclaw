import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../shared/send_trouble.dart';
import '../shared/signs.dart';
import 'whatsapp_events.dart';
import 'whatsapp_outbound.dart';
import 'whatsapp_problems.dart';

/// Reactions, corrections and deletions in a chat the agent may write to, which
/// the adapter has made sure of.
final class WhatsAppChanges {
  WhatsAppChanges({
    required this._outbound,
    required this._pace,
    required this._clock,
    required this._why,
  });

  /// The apps of WhatsApp ignore what comes later, without a word.
  static const Duration _editWindow = Duration(minutes: 15);
  static const Duration _deleteWindow = Duration(hours: 48);

  final WhatsAppOutbound _outbound;
  final SendingPace _pace;
  final Clock _clock;
  final String Function(SendTrouble trouble, [String details]) _why;

  Future<SendOutcome> change(
    WhatsAppClient client,
    WaChatId chat,
    OutgoingMessage message, {
    required bool isToOneself,
    required CancelToken cancel,
  }) async {
    final change = message.change!;
    final age = change.at == null
        ? Duration.zero
        : _clock.now().difference(change.at!);
    final List<Future<void> Function()> steps;
    var ids = change.ids;
    switch (change.act) {
      case MessageAct.react:
        final key = keyOfReply(ids.single, chat);
        if (key == null) return SendRefused(_why(SendTrouble.notThere));
        final sign = change.sign.trim();
        if (sign.isNotEmpty && !isEmoji(sign)) {
          return SendRefused(_why(SendTrouble.otherSigns, someEmoji));
        }
        ids = [if (sign.isNotEmpty) sign];
        steps = [() => client.react(key, sign, cancel: cancel)];
      case MessageAct.edit:
        if (age >= _editWindow) return SendRefused(_why(SendTrouble.tooLate));
        final texts = _outbound.textsOf(message.text, isSigned: isToOneself);
        if (texts.length != 1) {
          return SendRefused(
            _why(texts.isEmpty ? SendTrouble.empty : SendTrouble.tooLongForOne),
          );
        }
        steps = [
          () => client.edit(chat, ids.single, texts.single, cancel: cancel),
        ];
      case MessageAct.delete:
        if (age >= _deleteWindow) return SendRefused(_why(SendTrouble.tooLate));
        steps = [
          for (final id in ids) () => client.revoke(chat, id, cancel: cancel),
        ];
    }
    for (final step in steps) {
      final failure = await _attempt(step, cancel);
      if (failure != null) return failure;
    }
    return SendSucceeded(ids);
  }

  Future<SendOutcome?> _attempt(
    Future<void> Function() step,
    CancelToken cancel,
  ) async {
    if (cancel.isCancelled) return SendDeferred(_why(SendTrouble.interrupted));
    if (_pace.take() case final wait?) {
      return SendDeferred(_why(SendTrouble.mustWait), retryAfter: wait);
    }
    try {
      await step();
      return null;
    } on WaNotSent catch (problem) {
      return outcomeOf(problem, _why);
    } on WaClosed catch (closed) {
      return SendDeferred(
        _why(SendTrouble.unreachable),
        retryAfter: closed.retryAfter,
      );
    } on CancelledException {
      return SendUncertain(_why(SendTrouble.interrupted));
    }
  }
}
