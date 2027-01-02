import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart' show immutable;

/// What brings an agent back to work.
enum Remedy {
  /// Connects a company whose models can be used.
  addAccount,

  /// Opens the account whose key or sign-in is no longer valid.
  openAccount,

  /// Opens the page of the company where money is added.
  openBilling,
  chooseModel,
  tryAgain,

  /// Goes on where the agent stopped.
  goOn,
  summarize,
  newChat,
}

/// The way out of a [ChatFailure]: one thing that repairs it, and at most one
/// other way.
@immutable
final class WayOut {
  /// [isPhone] tells whether the accounts of the machine are in this app, and
  /// [hasBilling] whether the page is known where credit is sold. With
  /// [isRepaired] the user has already changed what was in the way.
  factory WayOut.of(
    ChatFailure failure, {
    required MachineInfo info,
    required bool isPhone,
    required bool hasBilling,
    required DateTime now,
    bool isRepaired = false,
  }) {
    // Saying it once more could do things twice.
    final again = failure.canContinue || !failure.canRetry
        ? Remedy.goOn
        : Remedy.tryAgain;
    final model = info.can(Ability.chooseModel) ? Remedy.chooseModel : null;
    // What is repaired on another machine does not show here.
    final elsewhere = (model ?? again, model == null ? null : again);
    final (Remedy? first, Remedy? second) = switch (failure.kind) {
      FailureKind.noAccount => (isPhone ? Remedy.addAccount : again, null),
      FailureKind.accountRefused =>
        isPhone ? (Remedy.openAccount, null) : elsewhere,
      FailureKind.noCredit =>
        hasBilling ? (Remedy.openBilling, model) : elsewhere,
      FailureKind.rateLimited || FailureKind.overloaded => (again, model),
      FailureKind.modelUnavailable => (model ?? again, null),
      FailureKind.tooLong => (
        info.can(Ability.compact) ? Remedy.summarize : Remedy.newChat,
        null,
      ),
      FailureKind.refused => (model, null),
      FailureKind.noConnection ||
      FailureKind.timeout ||
      FailureKind.stepLimit ||
      FailureKind.interrupted ||
      FailureKind.other => (again, null),
    };
    if (isRepaired) {
      return WayOut._(again, first == again ? second : first);
    }
    final retryAt = failure.retryAt;
    if (retryAt == null || !retryAt.isAfter(now)) {
      return WayOut._(first, second);
    }
    // From the moment of the failure, so that a long limit does not turn into a
    // countdown near its end.
    return retryAt.difference(failure.at ?? now) > _longestCountdown
        ? WayOut._(first, second, endsAt: retryAt)
        : WayOut._(first, second, retryAt: first == again ? retryAt : null);
  }

  const WayOut._(this.first, this.second, {this.retryAt, this.endsAt});

  /// Nobody watches a longer one.
  static const Duration _longestCountdown = Duration(minutes: 2);

  final Remedy? first;
  final Remedy? second;

  /// [first] is of no use before, and it is not long.
  final DateTime? retryAt;

  /// When a limit ends that lasts longer. It can end sooner, or credit can be
  /// bought, so [first] stays.
  final DateTime? endsAt;
}
