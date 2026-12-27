import 'package:fc_hermes/fc_hermes.dart';

import '../api/machine.dart';
import '../api/trouble.dart';
import 'troubles.dart';

/// What the screen shows for a state of the connection. See [failureTrouble]
/// for the failures.
///
/// | HermesConnectionState    | MachineLink                              |
/// |--------------------------|------------------------------------------|
/// | HermesDisconnected       | LinkResting                              |
/// | HermesConnecting         | LinkConnecting, with the last failure    |
/// | HermesConnected          | LinkUp                                   |
/// | HermesRetrying           | LinkWaiting until now + retryIn          |
/// | HermesWaitingForNetwork  | LinkNoNetwork                            |
/// | HermesBlocked            | LinkBlocked                              |
/// | HermesClosed             | LinkResting                              |
MachineLink linkOf(
  HermesConnectionState state, {
  required DateTime now,
  GatewayAddress? address,
  bool hadSignedIn = false,
}) {
  Trouble trouble(HermesFailure failure) =>
      failureTrouble(failure, address: address, hadSignedIn: hadSignedIn);
  return switch (state) {
    HermesDisconnected() || HermesClosed() => const LinkResting(),
    HermesConnecting(:final lastFailure) => LinkConnecting(
      last: lastFailure == null ? null : trouble(lastFailure),
    ),
    HermesConnected() => const LinkUp(),
    HermesRetrying(:final failure, :final retryIn) => LinkWaiting(
      trouble: trouble(failure),
      retryAt: now.add(retryIn),
    ),
    HermesWaitingForNetwork() => const LinkNoNetwork(),
    HermesBlocked(:final failure) => LinkBlocked(trouble(failure)),
  };
}
