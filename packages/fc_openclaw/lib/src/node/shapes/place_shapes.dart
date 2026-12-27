import 'package:fc_core/fc_core.dart';

import '../node_error.dart';
import '../node_operation.dart';

enum LocationAccuracy { coarse, balanced, precise }

/// Parameters of `location.get`.
final class LocationQuery {
  const LocationQuery({
    this.timeout = const Duration(seconds: 10),
    this.maxAge,
    this.accuracy = LocationAccuracy.precise,
  });

  factory LocationQuery.fromJson(JsonMap json) {
    final maxAgeMs = json.integer('maxAgeMs');
    return LocationQuery(
      timeout: Duration(
        milliseconds: clampedInt(
          json,
          'timeoutMs',
          orElse: 10000,
          min: 1000,
          max: 60000,
        ),
      ),
      maxAge: maxAgeMs == null || maxAgeMs < 0
          ? null
          : Duration(milliseconds: maxAgeMs),
      accuracy:
          LocationAccuracy.values.asNameMap()[json.str('desiredAccuracy')] ??
          LocationAccuracy.precise,
    );
  }

  final Duration timeout;

  /// Accept a known position up to this old.
  final Duration? maxAge;
  final LocationAccuracy accuracy;
}

/// Result of `location.get`.
final class LocationFix {
  const LocationFix({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.time,
    required this.isPrecise,
    this.altitudeMeters,
    this.speedMps,
    this.headingDegrees,
    this.source,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final double? altitudeMeters;

  /// In meters per second.
  final double? speedMps;
  final double? headingDegrees;
  final DateTime time;

  /// False if the user shares an approximate position only.
  final bool isPrecise;

  /// `gps`, `network` or `fused`.
  final String? source;

  JsonMap toJson() => {
    'lat': latitude,
    'lon': longitude,
    'accuracyMeters': accuracyMeters,
    'altitudeMeters': ?altitudeMeters,
    'speedMps': ?speedMps,
    'headingDeg': ?headingDegrees,
    'timestamp': isoText(time),
    'isPrecise': isPrecise,
    'source': ?source,
  };
}

/// A stretch of time, as `motion.*` commands take it. Null ends mean the
/// default: from the start of today until now.
final class MotionRange {
  const MotionRange({this.start, this.end, this.limit = 200});

  factory MotionRange.fromJson(JsonMap json) {
    final range = MotionRange(
      start: isoTime(json, 'startISO'),
      end: isoTime(json, 'endISO'),
      limit: clampedInt(json, 'limit', orElse: 200, min: 1, max: 1000),
    );
    final (start, end) = (range.start, range.end);
    if (start != null && end != null && !end.isAfter(start)) {
      throw const NodeCommandException.invalid('endISO must be after startISO');
    }
    return range;
  }

  final DateTime? start;
  final DateTime? end;

  /// Only for `motion.activity`.
  final int limit;

  bool get isGiven => start != null || end != null;
}

enum MotionKind { walking, running, cycling, automotive, stationary, unknown }

enum MotionConfidence { low, medium, high, unknown }

typedef MotionActivity = ({
  DateTime start,
  DateTime end,
  Set<MotionKind> kinds,
  MotionConfidence confidence,
});

/// Result of `motion.activity`, oldest first.
final class MotionActivities {
  const MotionActivities(this.activities);

  final List<MotionActivity> activities;

  JsonMap toJson() => {
    'activities': [
      for (final a in activities)
        {
          'startISO': isoText(a.start),
          'endISO': isoText(a.end),
          'confidence': a.confidence.name,
          'isWalking': a.kinds.contains(MotionKind.walking),
          'isRunning': a.kinds.contains(MotionKind.running),
          'isCycling': a.kinds.contains(MotionKind.cycling),
          'isAutomotive': a.kinds.contains(MotionKind.automotive),
          'isStationary': a.kinds.contains(MotionKind.stationary),
          'isUnknown': a.kinds.isEmpty || a.kinds.contains(MotionKind.unknown),
        },
    ],
  };
}

/// Result of `motion.pedometer`.
final class PedometerReading {
  const PedometerReading({
    required this.start,
    required this.end,
    this.steps,
    this.distanceMeters,
    this.floorsAscended,
    this.floorsDescended,
  });

  final DateTime start;
  final DateTime end;
  final int? steps;
  final double? distanceMeters;
  final int? floorsAscended;
  final int? floorsDescended;

  JsonMap toJson() => {
    'startISO': isoText(start),
    'endISO': isoText(end),
    'steps': ?steps,
    'distanceMeters': ?distanceMeters,
    'floorsAscended': ?floorsAscended,
    'floorsDescended': ?floorsDescended,
  };
}
