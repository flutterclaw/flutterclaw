import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import 'asked_prompt.dart';
import 'outlets.dart';

final Logger _log = Logger('fc.channels.questions');

/// Shows in the chats what became of the questions that are over.
final class ClosedQuestions {
  ClosedQuestions(this._runtime, this._outlets);

  final ClawRuntime _runtime;
  final Outlets _outlets;

  /// By the values of their buttons: people tap twice.
  final Map<String, (DeliveryTarget, ShownQuestion)> _ended = {};
  static const int _limit = 100;

  /// Ends [shown], which stands in [target].
  void add(DeliveryTarget target, ShownQuestion shown, String outcome) {
    shown.outcome = outcome;
    for (final value in shown.buttons.keys) {
      if (_ended.length >= _limit) _ended.remove(_ended.keys.first);
      _ended[value] = (target, shown);
    }
    unawaited(show(target, shown));
  }

  /// Takes a tap on a button of no open question.
  Future<void> press(ButtonPressed event, {required String channel}) async {
    if (_ended[event.value] case (final target, final shown)?) {
      await show(target, shown);
    } else if (event.value.startsWith(ShownQuestion.buttonPrefix)) {
      await _closeOld(event, channel);
    }
  }

  /// A button from before a restart.
  Future<void> _closeOld(ButtonPressed event, String channel) async {
    final target = DeliveryTarget(
      channel: channel,
      chatId: event.chat.id,
      threadId: event.chat.threadId,
    );
    final text = _runtime.say('This question is closed.');
    try {
      await _outlets.run(
        target,
        (adapter, cancel) => switch (event.messageId) {
          final messageId? => adapter.closeQuestion(
            target,
            messageId,
            text,
            cancel: cancel,
          ),
          // The messenger did not say where the button is.
          null => adapter.send(
            OutgoingMessage(target: target, text: text),
            cancel: cancel,
          ),
        },
      );
    } on Exception catch (error) {
      _log.info('An old question stays: ${error.runtimeType}');
    }
  }

  /// Shows the outcome in place of the buttons, once. Does nothing while the
  /// message is still on its way.
  Future<void> show(DeliveryTarget target, ShownQuestion shown) async {
    final messageId = shown.messageId;
    if (messageId == null || shown.outcome == null || shown.isClosed) return;
    shown.isClosed = true;
    try {
      await _outlets.run(
        target,
        (adapter, cancel) => adapter.closeQuestion(
          target,
          messageId,
          '${shown.text}\n\n${shown.outcome}',
          cancel: cancel,
        ),
      );
    } on Exception catch (error) {
      // A tap on one of its buttons tries again.
      shown.isClosed = false;
      _log.info(
        'A question on ${target.channel} stays open: ${error.runtimeType}',
      );
    }
  }

  void clear() => _ended.clear();
}
