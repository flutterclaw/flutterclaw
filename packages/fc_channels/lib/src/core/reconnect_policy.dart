import 'dart:math';

import 'package:fc_core/fc_core.dart';

/// How long a channel waits before it connects again.
///
/// The delays are random and grow up to a limit, which depends on whether
/// anybody is looking and on the battery. The limit may change at any time. The
/// failures so far still count, or a phone whose battery goes up and down would
/// try more often than one that is full.
final class ReconnectPolicy {
  ReconnectPolicy({required Random random})
    : _backoff = ReconnectBackoff(stableAfter: stableAfter, random: random);

  /// A connection that lived this long counts as working, and the next failure
  /// starts with the shortest delay again.
  static const Duration stableAfter = Duration(seconds: 60);

  final ReconnectBackoff _backoff;

  /// The wait before the next attempt, never longer than [limit].
  Duration next(Duration limit) {
    _backoff.cap = limit;
    return _backoff.next();
  }

  void connectionClosed(Duration lifetime) =>
      _backoff.connectionClosed(lifetime);

  void reset() => _backoff.reset();
}
