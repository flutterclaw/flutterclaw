import 'dart:async';

import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/fleet.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import 'openclaw_core.dart';
import 'openclaw_errors.dart';

/// How long an examination waits for the gateway to answer.
const _patience = Duration(seconds: 20);

/// Looks at the way to a gateway one step after the other and reports after
/// each.
Stream<Checkup> examineGateway(
  OpenClawCore core, {
  required bool isOnline,
}) async* {
  final steps = {
    for (final step in CheckStep.values) step: CheckResult.pending,
  };
  Trouble? problem;
  Checkup report({bool isDone = false}) =>
      Checkup(steps: Map.of(steps), problem: problem, isDone: isDone);
  Checkup fail(CheckStep at, Trouble trouble) {
    problem = trouble;
    var later = false;
    for (final step in CheckStep.values) {
      if (step == at) {
        steps[step] = CheckResult.failed;
        later = true;
      } else if (later) {
        steps[step] = CheckResult.skipped;
      }
    }
    return report(isDone: true);
  }

  // A gateway on this phone needs no network.
  final address = GatewayAddress.tryParse(core.record.address);
  if (!isOnline && !(address?.isLoopback ?? false)) {
    yield fail(CheckStep.network, const Trouble(TroubleKind.offline));
    return;
  }
  steps[CheckStep.network] = CheckResult.ok;
  yield report();

  if (address == null) {
    yield fail(CheckStep.address, const Trouble(TroubleKind.unknownHost));
    return;
  }
  steps[CheckStep.address] = CheckResult.ok;
  yield report();
  if (!address.isSafe) {
    yield fail(
      CheckStep.encryption,
      problemTrouble(UnsafeAddress('${address.uri}')),
    );
    return;
  }
  steps[CheckStep.encryption] = CheckResult.ok;
  yield report();

  if (!await core.secrets.isSignedIn()) {
    steps[CheckStep.program] = CheckResult.skipped;
    yield fail(CheckStep.signIn, const Trouble(TroubleKind.signInNeeded));
    return;
  }
  final status = await _settle(core);
  if (status is ConnectionReady) {
    for (final step in CheckStep.values) {
      steps[step] = CheckResult.ok;
    }
    yield report(isDone: true);
    return;
  }
  final link = core.link.value;
  final trouble = switch (link) {
    LinkBlocked(:final trouble) || LinkWaiting(:final trouble) => trouble,
    _ => const Trouble(TroubleKind.timeout),
  };
  final at = switch (trouble.kind) {
    TroubleKind.certificate || TroubleKind.notEncrypted => CheckStep.encryption,
    TroubleKind.signedOut ||
    TroubleKind.codeExpired ||
    TroubleKind.signInNeeded ||
    TroubleKind.waitingForApproval ||
    TroubleKind.rejected ||
    TroubleKind.notAllowed => CheckStep.signIn,
    TroubleKind.machineTooOld || TroubleKind.appTooOld => CheckStep.version,
    TroubleKind.unknownHost => CheckStep.address,
    _ => CheckStep.program,
  };
  // Whatever answered up to here is in order.
  for (final step in CheckStep.values) {
    if (step == at) break;
    steps[step] = CheckResult.ok;
  }
  yield fail(at, trouble);
}

/// Connects, or waits for the attempt that runs, until there is an outcome.
Future<ConnectionStatus?> _settle(OpenClawCore core) async {
  core.retry();
  final deadline = Completer<void>();
  final timer = core.setup.timers(_patience, deadline.complete);
  try {
    while (!core.isClosed) {
      final status = core.connection?.status;
      if (status is ConnectionReady ||
          status is ConnectionBlocked ||
          status is ConnectionWaiting) {
        return status;
      }
      if (deadline.isCompleted) return status;
      final changed = Completer<void>();
      final subscription = core.link.changes.listen((_) {
        if (!changed.isCompleted) changed.complete();
      });
      await Future.any([changed.future, deadline.future]);
      await subscription.cancel();
    }
    return null;
  } finally {
    timer.cancel();
  }
}
