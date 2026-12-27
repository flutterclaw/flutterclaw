import '../wire/server_info.dart';
import 'failure.dart';

/// What a connection is doing, for the UI and for deciding what can be sent.
sealed class HermesConnectionState {
  const HermesConnectionState();
}

/// Not connected on purpose: never started, or suspended.
final class HermesDisconnected extends HermesConnectionState {
  const HermesDisconnected();
}

/// Opening the socket, or greeting the server.
final class HermesConnecting extends HermesConnectionState {
  const HermesConnecting({this.lastFailure});

  /// Why the previous attempt failed. Null on the first one.
  final HermesFailure? lastFailure;
}

/// Connected. Requests can be sent.
final class HermesConnected extends HermesConnectionState {
  const HermesConnected({required this.ready, required this.features});

  final HermesReady ready;
  final HermesServerFeatures features;
}

/// Will try again by itself after [retryIn].
final class HermesRetrying extends HermesConnectionState {
  const HermesRetrying({required this.failure, required this.retryIn});

  final HermesFailure failure;
  final Duration retryIn;
}

/// Waits for the system to report a network. No attempts are made.
final class HermesWaitingForNetwork extends HermesConnectionState {
  const HermesWaitingForNetwork();
}

/// Needs the user: only `retryNow` tries again.
final class HermesBlocked extends HermesConnectionState {
  const HermesBlocked(this.failure);

  final HermesFailure failure;
}

/// Closed for good.
final class HermesClosed extends HermesConnectionState {
  const HermesClosed();
}
