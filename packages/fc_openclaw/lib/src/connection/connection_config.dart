import 'package:meta/meta.dart';

/// Durations a connection works with. The defaults suit a phone.
@immutable
final class ConnectionTimings {
  const ConnectionTimings({
    this.open = const Duration(seconds: 12),
    this.challenge = const Duration(seconds: 6),
    this.hello = const Duration(seconds: 30),
    this.request = const Duration(seconds: 30),
    this.probe = const Duration(seconds: 5),
    this.pairingChecks = const [
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
    ],
    this.pairingWindow = const Duration(minutes: 10),
  });

  /// For DNS, TCP, TLS and the WebSocket upgrade together.
  final Duration open;

  /// For the gateway's challenge once the socket is open.
  final Duration challenge;

  /// For the answer to `connect`. The gateway itself gives up after 30 seconds;
  /// whoever leaves earlier can lose the token it grants for a setup code.
  final Duration hello;

  /// Default for a request.
  final Duration request;

  /// For the sign of life after the phone woke up or changed networks.
  final Duration probe;

  /// Waits between looks at a pending pairing request; the last one repeats.
  /// A look also keeps the request alive, which the gateway drops after five
  /// minutes.
  final List<Duration> pairingChecks;

  /// How long to keep looking before the user has to ask again.
  final Duration pairingWindow;
}
