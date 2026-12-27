import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// How long a channel waits before it connects again.
///
/// The delays are random and grow up to a limit that depends on whether anybody
/// is looking and on the battery. When that limit changes, the series starts
/// over: somebody who opens the app does not wait for a delay from the night.
final class ReconnectPolicy {
  ReconnectPolicy({required this._random});

  /// A connection that lived this long counts as working, and the next failure
  /// starts with the shortest delay again.
  static const Duration stableAfter = Duration(seconds: 60);

  final Random _random;
  late ReconnectBackoff _backoff = _newBackoff(const Duration(seconds: 15));

  static Duration limitFor(DeviceStatus status) =>
      switch ((status.isForeground, status.isLowPowerMode)) {
        (true, false) => const Duration(seconds: 15),
        (true, true) => const Duration(minutes: 1),
        (false, false) => const Duration(minutes: 5),
        (false, true) => const Duration(minutes: 15),
      };

  ReconnectBackoff _newBackoff(Duration cap) =>
      ReconnectBackoff(cap: cap, stableAfter: stableAfter, random: _random);

  Duration next(DeviceStatus status) {
    final limit = limitFor(status);
    if (limit != _backoff.cap) _backoff = _newBackoff(limit);
    return _backoff.next();
  }

  void connectionClosed(Duration lifetime) =>
      _backoff.connectionClosed(lifetime);

  void reset() => _backoff.reset();
}
