import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:geolocator/geolocator.dart';

/// The calls of geolocator that the app makes.
abstract interface class LocationSource {
  /// Whether location is switched on in the settings of the phone.
  Future<bool> isEnabled();

  /// Whether the user shares only an approximate place.
  Future<bool> isApproximate();

  /// The position the system has at hand, without measuring.
  Future<Position?> lastKnown();

  /// Measures. Throws a `TimeoutException` after [timeout] and leaves nothing
  /// running.
  Future<Position> measure({
    required bool isPrecise,
    required Duration timeout,
    required Duration maxAge,
  });
}

final class SystemLocationSource implements LocationSource {
  const SystemLocationSource({
    required this._isAndroid,
    this._clock = const SystemClock(),
  });

  final bool _isAndroid;
  final Clock _clock;

  @override
  Future<bool> isEnabled() => Geolocator.isLocationServiceEnabled();

  @override
  Future<bool> isApproximate() async =>
      await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced;

  @override
  Future<Position?> lastKnown() => Geolocator.getLastKnownPosition();

  @override
  Future<Position> measure({
    required bool isPrecise,
    required Duration timeout,
    required Duration maxAge,
  }) {
    final accuracy = isPrecise ? LocationAccuracy.high : LocationAccuracy.low;
    if (_isAndroid) {
      return Geolocator.getCurrentPosition(
        locationSettings: AndroidSettings(
          accuracy: accuracy,
          timeLimit: timeout,
        ),
      );
    }
    // A single request of iOS keeps the receiver on for minutes after Dart
    // stopped waiting. A stream ends the measurement when it is cancelled.
    // It may start with an old position, which is left out.
    final oldest = maxAge < const Duration(seconds: 5)
        ? const Duration(seconds: 5)
        : maxAge;
    final positions = Geolocator.getPositionStream(
      locationSettings: AppleSettings(
        accuracy: accuracy,
        allowBackgroundLocationUpdates: false,
      ),
    );
    return bestOf(
      positions.where(
        (position) => _clock.now().difference(position.timestamp) <= oldest,
      ),
      enough: isPrecise ? preciseEnough : double.infinity,
      timeout: timeout,
    );
  }
}

/// A position less accurate than this, in meters, does not answer a precise
/// question.
const double preciseEnough = 100;

/// The first of [positions] that is accurate to [enough] meters, or the most
/// accurate one after [timeout]: the first guess of a phone can be kilometers
/// off, and indoors none may ever be good.
///
/// Throws a [TimeoutException] when there was none at all.
Future<Position> bestOf(
  Stream<Position> positions, {
  required double enough,
  required Duration timeout,
}) async {
  final found = Completer<Position>();
  Position? best;
  final timer = Timer(timeout, () {
    if (found.isCompleted) return;
    final position = best;
    if (position != null) {
      found.complete(position);
    } else {
      found.completeError(TimeoutException('No position', timeout));
    }
  });
  final listening = positions.listen(
    (position) {
      // Less than zero is how iOS says that it does not know the place.
      if (position.accuracy < 0) return;
      if (position.accuracy <= (best?.accuracy ?? double.infinity)) {
        best = position;
      }
      if (position.accuracy <= enough && !found.isCompleted) {
        found.complete(position);
      }
    },
    onError: (Object error, StackTrace stack) {
      if (!found.isCompleted) found.completeError(error, stack);
    },
    onDone: () {
      if (!found.isCompleted) {
        found.completeError(TimeoutException('No position'));
      }
    },
  );
  try {
    return await found.future;
  } finally {
    timer.cancel();
    await listening.cancel();
  }
}
