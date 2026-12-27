import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// How long one attempt to connect may take before the user hears about it.
const Duration reachTimeout = Duration(seconds: 20);

/// Makes one fresh attempt to connect, with whatever sign-in there is now, and
/// leaves the connection trying.
///
/// Unlike [HermesConnection.whenConnected] it ends with the first failure, so
/// that somebody who waits in front of the screen learns why. Throws a
/// [HermesFailure], a `TimeoutException` or a [CancelledException].
Future<void> reach(HermesConnection connection, {CancelToken? cancel}) async {
  if (connection.state is HermesConnected) return;
  await connection.suspend();
  cancel?.throwIfCancelled();
  final done = Completer<void>();
  final subscription = connection.states.listen((state) {
    if (done.isCompleted) return;
    switch (state) {
      case HermesConnected():
        done.complete();
      case HermesRetrying(:final failure) || HermesBlocked(:final failure):
        done.completeError(failure);
      case HermesWaitingForNetwork():
        done.completeError(const HermesFailure(HermesFailureKind.offline));
      case HermesClosed():
        done.completeError(const CancelledException('Closed'));
      case HermesDisconnected() || HermesConnecting():
    }
  });
  try {
    connection.start();
    final attempt = done.future.timeout(reachTimeout);
    await (cancel?.race(attempt) ?? attempt);
  } finally {
    done.future.ignore();
    await subscription.cancel();
  }
}
