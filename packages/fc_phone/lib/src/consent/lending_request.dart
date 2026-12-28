import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'borrower.dart';

/// An agent of another machine wants to do something, or has done it.
@immutable
final class LendingRequest {
  const LendingRequest({
    required this.borrower,
    required this.action,
    this.detail,
    this.from,
    this.to,
    this.chatId,
    this.isAllowed = false,
  });

  final Borrower borrower;
  final LentAction action;

  /// What it is about, as the agent has written it: a title, a name, a command.
  /// It can be long, and it can try to deceive.
  final String? detail;

  /// The time it is about.
  final DateTime? from;
  final DateTime? to;

  /// The chat it comes from, if the machine tells.
  final String? chatId;

  /// Whether the user has already said yes to exactly this, somewhere else in
  /// the app. It spares the card; what is switched off stays off.
  final bool isAllowed;
}

enum LendingAnswer {
  /// Not this time.
  refuse,

  /// This time.
  once,

  /// Until the chat ends, at most for some hours. Only for a request with a
  /// [LendingRequest.chatId].
  forThisChat,

  /// From now on without asking, for this kind of action. Never offered for a
  /// shell.
  always,

  /// Switches this ability off for the agent.
  never,
}

/// Shows a card, or a notification while the app is not on the screen.
///
/// When [cancel] fires, nobody waits for the answer any more and the question
/// goes away. Without an answer it is a refusal.
typedef AskAboutLending = Future<LendingAnswer> Function(
  LendingRequest request,
  CancelToken cancel,
);

enum LendingOutcome {
  done,

  /// By the user, or by an earlier decision.
  refused,

  /// Nobody answered in time.
  unanswered,

  /// Not possible at that moment, or it went wrong.
  failed,
}

/// A line of the history.
@immutable
final class LendingEntry {
  const LendingEntry({
    required this.id,
    required this.at,
    required this.request,
    required this.outcome,
    this.problem,
  });

  final int id;
  final DateTime at;
  final LendingRequest request;
  final LendingOutcome outcome;

  /// For [LendingOutcome.failed], in the language of that moment.
  final String? problem;
}

/// What agents of other machines did with this phone. Kept for 90 days.
abstract interface class LendingHistory {
  /// From new to old, before the entry [before].
  Future<List<LendingEntry>> read({
    String? machineId,
    String? agentId,
    int? before,
    int limit = 50,
  });

  /// Broadcast.
  Stream<LendingEntry> get added;

  Future<void> clear({String? machineId});
}
