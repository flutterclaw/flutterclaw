import 'package:fc_client/fc_client.dart';

import '../../../words/words.dart';

/// What the user can do about a run that failed.
enum RunRemedy { openAccounts, editRoutine }

extension RunAdvice on Words {
  /// Why the run [latest] failed and what helps, in the words of the app. Null
  /// before it is known.
  ({String text, RunRemedy? remedy}) adviceFor(
    LatestFailure latest, {
    required bool isPhone,
    required bool isAndroid,
  }) {
    final (text, remedy) = switch (latest.kind) {
      null when latest.saidSo => (routinesFailAgent, null),
      FailureKind.noAccount => (routinesFailNoAccount, RunRemedy.openAccounts),
      FailureKind.accountRefused => (
        routinesFailRefusedAccount,
        RunRemedy.openAccounts,
      ),
      FailureKind.noCredit => (routinesFailCredit, RunRemedy.editRoutine),
      FailureKind.rateLimited ||
      FailureKind.overloaded => (routinesFailBusy, null),
      FailureKind.modelUnavailable => (
        routinesFailModel,
        RunRemedy.editRoutine,
      ),
      FailureKind.tooLong => (routinesFailTooLong, RunRemedy.editRoutine),
      FailureKind.refused => (routinesFailDeclined, RunRemedy.editRoutine),
      FailureKind.noConnection ||
      FailureKind.timeout => (routinesFailNetwork, null),
      FailureKind.stepLimit => (routinesFailSteps, null),
      FailureKind.interrupted when isPhone && !isAndroid => (
        routinesFailInterruptedIos,
        null,
      ),
      FailureKind.interrupted => (routinesFailInterrupted, null),
      FailureKind.other ||
      null when latest.hasAnswer => (routinesFailAfter, null),
      FailureKind.other || null => (
        latest.hasChat ? routinesFailedAgain : routinesFailedAgainOnly,
        null,
      ),
    };
    return (
      text: text,
      // The accounts of another machine are not here.
      remedy: remedy == RunRemedy.openAccounts && !isPhone ? null : remedy,
    );
  }
}

/// What is known about a run that failed.
typedef LatestFailure = ({
  FailureKind? kind,
  bool hasAnswer,
  bool saidSo,
  bool hasChat,
});
