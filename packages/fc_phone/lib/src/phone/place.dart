import 'package:meta/meta.dart';

abstract interface class Locator {
  /// Where the phone is. A position that was measured less than [maxAge] ago is
  /// good enough. Fails after [timeout].
  Future<Place> current({
    bool isPrecise = true,
    Duration maxAge = const Duration(minutes: 1),
    Duration timeout = const Duration(seconds: 15),
  });
}

@immutable
final class Place {
  const Place({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.measuredAt,
    this.isPrecise = true,
    this.altitudeMeters,
    this.speedMps,
    this.headingDegrees,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime measuredAt;

  /// False when the user shares only an approximate place.
  final bool isPrecise;
  final double? altitudeMeters;
  final double? speedMps;
  final double? headingDegrees;
}
