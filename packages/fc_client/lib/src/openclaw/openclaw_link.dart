import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/machine.dart';
import '../api/trouble.dart';
import 'openclaw_errors.dart';

/// What the screen shows for a connection to a gateway. This is the whole
/// table:
///
/// | connection                      | link                                |
/// |---------------------------------|-------------------------------------|
/// | idle                            | resting                             |
/// | opening                         | connecting, with why the last ended |
/// | ready                           | up                                  |
/// | waiting                         | waiting, with the cause             |
/// | paused, no network              | no network                          |
/// | paused, in the background       | resting, or the problem that waits  |
/// | blocked, and looks again itself | blocked, or waiting for a limit     |
/// | blocked                         | blocked                             |
MachineLink openClawLink(ConnectionStatus status) => switch (status) {
  ConnectionIdle() => const LinkResting(),
  ConnectionOpening(:final after) => LinkConnecting(
    last: after == null ? null : causeTrouble(after),
  ),
  ConnectionReady() => const LinkUp(),
  ConnectionWaiting(:final cause, :final retryAt) => LinkWaiting(
    trouble: causeTrouble(cause),
    retryAt: retryAt,
  ),
  ConnectionPaused(reason: PauseReason.offline) => const LinkNoNetwork(),
  ConnectionPaused(:final problem?) => LinkBlocked(problemTrouble(problem)),
  ConnectionPaused() => const LinkResting(),
  ConnectionBlocked(
    problem: final TooManyAttempts problem,
    :final nextCheckAt?,
  ) =>
    LinkWaiting(trouble: problemTrouble(problem), retryAt: nextCheckAt),
  ConnectionBlocked(:final problem) => LinkBlocked(problemTrouble(problem)),
};

/// Why a connection ended without anybody's fault.
Trouble causeTrouble(DisconnectCause cause) => Trouble(switch (cause) {
  DisconnectCause.unreachable => TroubleKind.unreachable,
  DisconnectCause.timedOut => TroubleKind.timeout,
  DisconnectCause.connectionLost => TroubleKind.unreachable,
  DisconnectCause.gatewayRestarting ||
  DisconnectCause.gatewayStarting => TroubleKind.notReady,
  DisconnectCause.eventsLost ||
  DisconnectCause.accessChanged => TroubleKind.changed,
  DisconnectCause.closedByGateway => TroubleKind.unreachable,
}, detail: cause.name);
