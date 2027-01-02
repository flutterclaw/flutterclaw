import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcQuestionCard;

import '../../../app/parts/answering.dart';
import '../chat_acts.dart';
import '../lines/pending.dart';

/// Sends what the user writes so that the agent hears it, also while it waits for
/// an answer. Words answer a single question. Everything else takes the place of
/// the card, which would hold up the agent and the message until its time is over.
final class Replies {
  Replies(this._acts);

  /// How long a message waits until the machine knows that its question is
  /// skipped. Both go the same way, so that the message is never first.
  static const Duration _patience = Duration(seconds: 3);

  /// What does not go to the agent that asks.
  static final RegExp _beside = RegExp(
    r'^\s*/(btw|bg|background)(\s|$)',
    caseSensitive: false,
  );

  final ChatActs _acts;
  _Held? _held;

  /// What the machine is hearing an answer to. It is still open until the machine
  /// says so, and what is written next is no second answer.
  final Set<String> _settling = {};

  /// [asks] are those of the chat that are open.
  void send(
    ChatMessage message, {
    required SendMode mode,
    required List<Ask> asks,
  }) {
    // What was written first is said first.
    if (_held case final earlier?) _letGo(earlier);
    final pending = Pending.of(_acts.handle.timeline.value, asks);
    final cards = [
      for (final card in pending.questions)
        if (!_settling.contains(card.id)) card,
    ];
    final isWords = message.files.isEmpty;
    if (cards.isEmpty || _beside.hasMatch(message.text)) {
      _acts.send(message, mode: mode);
    } else if (pending.question case final question? when isWords) {
      unawaited(_answer(question, message));
    } else if (cards case [final card]
        when isWords && _chosenOn(card).isNotEmpty) {
      unawaited(_answerWithCard(card, message, mode));
    } else {
      unawaited(_sendInstead(cards, message, mode));
    }
  }

  Future<void> _answer(QuestionAsk ask, ChatMessage message) async {
    AskOutcome? outcome;
    final isDone = await _acts.perform(() async {
      outcome = await _settle(ask, {
        ask.questions.single.id: [message.text.trim()],
      });
    });
    if (!isDone) return _acts.giveBack(message);
    // The agent does not wait for it any more, but should hear it all the same.
    if (outcome == AskOutcome.tooLate) _acts.send(message);
  }

  Map<String, List<String>> _chosenOn(QuestionAsk card) => {
    ...card.given,
    for (final MapEntry(key: id, value: answer) in FcQuestionCard.chosenIn(
      _acts.scroll,
      card.cardId,
    ).entries)
      id: answer.said,
  };

  /// Nothing that was chosen on the [card] is lost: it goes together with the
  /// words, which answer the first question that is left.
  Future<void> _answerWithCard(
    QuestionAsk card,
    ChatMessage message,
    SendMode mode,
  ) async {
    final chosen = _chosenOn(card);
    final next = card.questions
        .where((question) => question.allowsOther)
        .where((question) => !chosen.containsKey(question.id))
        .firstOrNull;
    final AskOutcome outcome;
    try {
      outcome = await _settle(card, {
        ...chosen,
        ?next?.id: [message.text.trim()],
      });
    } on Exception {
      // Some machines want all answers or none.
      return _sendInstead([card], message, mode);
    }
    if (next == null || outcome == AskOutcome.tooLate) {
      _acts.send(message, mode: mode);
    }
  }

  /// Skips the [cards] and sends the whole [message] after that.
  Future<void> _sendInstead(
    List<QuestionAsk> cards,
    ChatMessage message,
    SendMode mode,
  ) async {
    if (_held case final earlier?) _letGo(earlier);
    final held = _held = _Held(message, mode);
    _acts.desk.hold(message);
    try {
      await _skip(cards).timeout(_patience);
    } on Exception {
      // Without the machine the cards stay, and the message waits for it.
    }
    if (identical(_held, held)) _letGo(held);
  }

  Future<void> _skip(List<QuestionAsk> cards) async {
    for (final card in cards) {
      await _settle(card, null);
    }
  }

  Future<AskOutcome> _settle(
    QuestionAsk card,
    Map<String, List<String>>? answers,
  ) async {
    _settling.add(card.id);
    try {
      return await _acts.handle.answer(card, answers);
    } finally {
      _settling.remove(card.id);
    }
  }

  void _letGo(_Held held) {
    _held = null;
    _acts.desk.letGo();
    _acts.send(held.message, mode: held.mode);
  }
}

final class _Held {
  const _Held(this.message, this.mode);

  final ChatMessage message;
  final SendMode mode;
}
