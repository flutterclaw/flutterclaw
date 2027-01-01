import 'package:fc_client/fc_client.dart';

import '../../../words/words.dart';

/// What the user can do about a run that failed.
enum RunRemedy {
  connectAccount,
  openAccount,
  openBilling,
  chooseModel,
  editRoutine,
}

extension RunAdvice on Words {
  /// Why the run [latest] failed and what helps, in the words of the app. Null
  /// before it is known.
  ({String text, List<RunRemedy> remedies}) adviceFor(
    LatestFailure latest, {
    required bool isPhone,
    required bool isAndroid,
  }) {
    final (text, remedies) = switch (latest.kind) {
      null when latest.saidSo => (routinesFailAgent, const <RunRemedy>[]),
      FailureKind.noAccount => (
        routinesFailNoAccount,
        const [RunRemedy.connectAccount],
      ),
      FailureKind.accountRefused => (
        routinesFailRefusedAccount,
        const [RunRemedy.openAccount],
      ),
      FailureKind.noCredit => (
        routinesFailCredit,
        const [RunRemedy.openBilling, RunRemedy.chooseModel],
      ),
      FailureKind.rateLimited ||
      FailureKind.overloaded => (routinesFailBusy, const <RunRemedy>[]),
      FailureKind.modelUnavailable => (
        routinesFailModel,
        const [RunRemedy.chooseModel],
      ),
      FailureKind.tooLong => (
        routinesFailTooLong,
        const [RunRemedy.editRoutine],
      ),
      FailureKind.refused => (
        routinesFailDeclined,
        const [RunRemedy.editRoutine],
      ),
      FailureKind.noConnection ||
      FailureKind.timeout => (routinesFailNetwork, const <RunRemedy>[]),
      FailureKind.stepLimit => (routinesFailSteps, const <RunRemedy>[]),
      FailureKind.interrupted when isPhone && !isAndroid => (
        routinesFailInterruptedIos,
        const <RunRemedy>[],
      ),
      FailureKind.interrupted => (routinesFailInterrupted, const <RunRemedy>[]),
      FailureKind.other ||
      null when latest.hasAnswer => (routinesFailAfter, const <RunRemedy>[]),
      FailureKind.other || null => (
        latest.hasChat ? routinesFailedAgain : routinesFailedAgainOnly,
        const <RunRemedy>[],
      ),
    };
    return (text: text, remedies: remedies);
  }
}

/// What is known about a run that failed.
typedef LatestFailure = ({
  FailureKind? kind,
  bool hasAnswer,
  bool saidSo,
  bool hasChat,
});
