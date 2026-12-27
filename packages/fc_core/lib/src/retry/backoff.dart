import 'dart:math';

/// Reconnect delays with full jitter: `random(0, min(cap, base * 2^attempt))`.
///
/// The attempt counter is reset only by a connection that proved stable, so a
/// server that accepts and drops connections is not hammered. These are the
/// values used by Hermes clients (`apps/shared/src/reconnect-backoff.ts`).
final class ReconnectBackoff {
  ReconnectBackoff({
    this.base = const Duration(milliseconds: 300),
    this.cap = const Duration(seconds: 15),
    this.stableAfter = const Duration(seconds: 5),
    Random? random,
  }) : _random = random ?? Random();

  final Duration base;

  /// The longest delay. It may change between two attempts, for example when
  /// somebody opens the app.
  Duration cap;

  /// How long a connection must live before [connectionClosed] forgets the
  /// earlier failures.
  final Duration stableAfter;
  final Random _random;
  int _attempt = 0;

  int get attempt => _attempt;

  Duration next() {
    final exponent = min(_attempt, 20);
    _attempt++;
    final ceiling = min(
      cap.inMilliseconds.toDouble(),
      base.inMilliseconds * pow(2, exponent).toDouble(),
    );
    return Duration(milliseconds: (_random.nextDouble() * ceiling).round());
  }

  /// Tells the policy how long the connection that just closed had lived.
  void connectionClosed(Duration lifetime) {
    if (lifetime >= stableAfter) _attempt = 0;
  }

  /// The network changed or the user asked to retry: start from the shortest
  /// delay again.
  void reset() => _attempt = 0;
}

/// Exponential backoff with up to [jitter] extra, for retrying requests.
final class RetryBackoff {
  RetryBackoff({
    this.base = const Duration(milliseconds: 1500),
    this.cap = const Duration(seconds: 30),
    this.jitter = 0.5,
    Random? random,
  }) : _random = random ?? Random();

  final Duration base;
  final Duration cap;
  final double jitter;
  final Random _random;

  /// Delay before retry number [retry], counted from 1.
  Duration delayFor(int retry) {
    final exponent = min(max(retry - 1, 0), 20);
    final wait = min(
      cap.inMilliseconds.toDouble(),
      base.inMilliseconds * pow(2, exponent).toDouble(),
    );
    return Duration(
      milliseconds: (wait * (1 + _random.nextDouble() * jitter)).round(),
    );
  }
}
