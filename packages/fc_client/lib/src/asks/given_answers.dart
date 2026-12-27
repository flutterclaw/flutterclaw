import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/asks.dart';
import '../api/timeline.dart';

/// What the user has answered on this phone: in a chat, in the list of requests
/// or in a notice.
///
/// Machines tell everybody that a request is over, but not whose answer that
/// was. Without this an open chat takes it for the answer of another device.
final class GivenAnswers {
  GivenAnswers(this._clock);

  /// Longer than anybody looks at one.
  static const int _maxKept = 200;

  final Clock _clock;
  final Map<String, ({AskState state, _Fate fate})> _given = {};
  final Map<String, Future<AskOutcome>> _sending = {};
  final StreamController<String> _changes = StreamController.broadcast(
    sync: true,
  );

  /// The ids of requests for which [stateOf] says something new.
  Stream<String> get changes => _changes.stream;

  /// What became of the request [askId]. [ended] is what the machine says about
  /// its end, and null while it waits.
  AskState stateOf(String askId, {AskState? ended}) => switch (_given[askId]) {
    null => ended ?? const AskOpen(),
    (:final state, fate: _Fate.counts) => state,
    (:final state, fate: _Fate.tooLate) => ended ?? state,
    (state: _, fate: _Fate.lost) => switch (ended) {
      null => const AskOpen(),
      AskAnswered(by: '', choice: null) => const AskOver(wasWithdrawn: true),
      _ => ended,
    },
  };

  /// Notes the [choice] of the user, which [send] tells the machine.
  Future<AskOutcome> decide(
    ApprovalAsk ask,
    ApprovalChoice choice,
    Future<AskOutcome> Function() send,
  ) => _once(ask, AskAnswered(choice: choice, at: _clock.now()), send);

  /// Notes the [answers] of the user, which [send] tells the machine. They are
  /// null when the user skips the questions.
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
    Future<AskOutcome> Function() send,
  ) => _once(
    ask,
    AskAnswered(
      answers: answers == null
          ? null
          : {
              for (final question in ask.questions)
                if (!question.isSecret) question.id: ?answers[question.id],
            },
      at: _clock.now(),
    ),
    send,
  );

  /// Two taps are one answer.
  Future<AskOutcome> _once(
    Ask ask,
    AskAnswered answer,
    Future<AskOutcome> Function() send,
  ) => _sending[ask.id] ??= _follow(ask, answer, send).whenComplete(() {
    _sending.remove(ask.id);
  });

  Future<AskOutcome> _follow(
    Ask ask,
    AskAnswered answer,
    Future<AskOutcome> Function() send,
  ) async {
    _put(ask.id, AskAnswering(choice: answer.choice), _Fate.counts);
    try {
      final outcome = await send();
      switch (outcome) {
        case AskOutcome.accepted:
          _put(ask.id, answer, _Fate.counts);
        case AskOutcome.tooLate:
          final now = _clock.now();
          final other = hasExpired(ask, now)
              ? const AskOver()
              : AskAnswered(by: '', at: now);
          _put(ask.id, other, _Fate.tooLate);
      }
      return outcome;
    } on Object {
      _put(ask.id, const AskOpen(), _Fate.lost);
      rethrow;
    }
  }

  void _put(String askId, AskState state, _Fate fate) {
    _given[askId] = (state: state, fate: fate);
    if (_given.length > _maxKept) _given.remove(_given.keys.first);
    if (!_changes.isClosed) _changes.add(askId);
  }

  void close() => unawaited(_changes.close());
}

enum _Fate {
  /// The machine has it, or gets it now.
  counts,

  /// The request was over before.
  tooLate,

  /// The user has to answer again. Should the request be over by then, nobody
  /// knows whether that was by this answer.
  lost,
}

/// Whether the machine has given up waiting for an answer to [ask].
bool hasExpired(Ask ask, DateTime now) {
  final end = ask.expiresAt;
  // The clocks of two machines are never quite the same.
  return end != null && !end.isAfter(now.add(const Duration(seconds: 2)));
}
