import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../phone/ability.dart';
import 'borrower.dart';
import 'lending_request.dart';

/// Cards about the same thing for the same agent come one after the other.
typedef CardLane = ({Borrower borrower, PhoneAbility ability, bool isChange});

/// What became of a card.
enum CardEnd {
  /// The user allowed exactly what is on it.
  once,

  /// The user refused exactly what is on it.
  refused,

  /// The user did not answer.
  unanswered,

  /// The rules have changed, by this card or on the page of the rules. They
  /// say what is allowed now.
  decided,
}

/// A question that the user is looking at, and the requests that wait for it.
final class LendingCard {
  LendingCard(this.subject);

  /// The request on the card, as it came.
  final LendingRequest subject;

  /// Takes the card away.
  final CancelToken cancel = CancelToken();
  final Completer<CardEnd> _end = Completer();
  int _asking = 0;
  bool _isGranted = false;

  bool get isOpen => !_end.isCompleted;

  void close(CardEnd end) {
    if (_end.isCompleted) return;
    _end.complete(end);
    cancel.cancel('Decided');
  }

  /// Waits until the card is gone. It goes away as soon as nobody wants to know
  /// what is on it any more, even if others wait for their turn.
  Future<CardEnd> wait(LendingRequest request, CancelToken token) async {
    final isAnswer = isAbout(request);
    if (isAnswer) _asking++;
    try {
      return await token.race(_end.future);
    } finally {
      if (isAnswer && --_asking == 0) close(CardEnd.unanswered);
    }
  }

  /// Whether an answer to this card is one to [request].
  bool isAbout(LendingRequest request) =>
      subject.action == request.action &&
      subject.detail == request.detail &&
      subject.from == request.from &&
      subject.to == request.to;

  /// Whether *this time* holds for [request]. Looking twice at the same thing
  /// is one thing; making the same change twice is not.
  bool grants(LendingRequest request) {
    if (!isAbout(request)) return false;
    if (request.action.isChange && _isGranted) return false;
    return _isGranted = true;
  }
}
