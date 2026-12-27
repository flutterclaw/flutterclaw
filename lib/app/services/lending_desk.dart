import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_phone/fc_phone.dart'
    show LendingAnswer, LendingBook, LendingHistory, LendingRequest;

export 'package:fc_phone/fc_phone.dart'
    show
        AbilityAccess,
        Access,
        Borrower,
        LendingAnswer,
        LendingBook,
        LendingEntry,
        LendingHistory,
        LendingOutcome,
        LendingRequest,
        LendingRules,
        LendingScope,
        LentAction;

/// Where agents on other machines ask for something of this phone, and where the
/// user answers.
final class LendingDesk {
  LendingDesk({required this.book, required this.history});

  /// What is allowed, by machine and agent.
  final LendingBook book;
  final LendingHistory history;

  /// Requests that wait for the user, oldest first.
  Live<List<OpenLending>> get requests => _requests;
  final _requests = LiveValue<List<OpenLending>>(const []);
  int _count = 0;

  /// Shows [request] until it is answered or [cancel] is cancelled, because the
  /// other side has stopped waiting. Then the answer is *refuse*.
  Future<LendingAnswer> ask(LendingRequest request, CancelToken cancel) async {
    final open = OpenLending._('lending-${++_count}', request, DateTime.now());
    _requests.value = [..._requests.value, open];
    try {
      return await Future.any([
        open._answer.future,
        cancel.whenCancelled.then((_) => LendingAnswer.refuse),
      ]);
    } finally {
      _requests.value = [
        for (final other in _requests.value)
          if (other != open) other,
      ];
    }
  }
}

final class OpenLending {
  OpenLending._(this.id, this.request, this.askedAt);

  final String id;
  final LendingRequest request;
  final DateTime askedAt;
  final _answer = Completer<LendingAnswer>();

  /// Only the first answer counts.
  void answer(LendingAnswer answer) {
    if (!_answer.isCompleted) _answer.complete(answer);
  }
}
