import 'dart:math';

import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../../phone/body.dart' as phone;
import '../../phone/phone_error.dart';
import '../coarse_place.dart';
import 'openclaw_desk.dart';

/// `location.get` and `motion.*`.
final class OpenClawPlaces {
  const OpenClawPlaces(this._desk);

  final OpenClawDesk _desk;

  void offer(Offer offer) {
    offer(NodeOperations.locationGet, LentAction.locate, _locate);
    offer(NodeOperations.motionActivity, LentAction.readMotion, _activity);
    offer(NodeOperations.motionPedometer, LentAction.countSteps, _pedometer);
  }

  Future<LocationFix> _locate(
    LocationQuery query,
    NodeInvocation invocation,
  ) => _desk.pass(NodeArea.location, invocation, LentAction.locate, (
    rules,
    _,
  ) async {
    final isPrecise =
        rules.scope.isPlacePrecise && query.accuracy != LocationAccuracy.coarse;
    final begun = _desk.clock.elapsed();
    try {
      final place = await _desk.phone.locator.current(
        isPrecise: isPrecise,
        maxAge: query.maxAge ?? const Duration(seconds: 15),
        timeout: query.timeout,
      );
      if (isPrecise && place.isPrecise) {
        return LocationFix(
          latitude: place.latitude,
          longitude: place.longitude,
          accuracyMeters: place.accuracyMeters,
          time: place.measuredAt,
          isPrecise: true,
          altitudeMeters: place.altitudeMeters,
          speedMps: place.speedMps,
          headingDegrees: place.headingDegrees,
        );
      }
      final coarse = coarsePlace(place.latitude, place.longitude);
      return LocationFix(
        latitude: coarse.latitude,
        longitude: coarse.longitude,
        accuracyMeters: max(place.accuracyMeters, coarseMeters),
        time: place.measuredAt,
        isPrecise: false,
      );
    } on PhoneFailed {
      if (_desk.clock.elapsed() - begun < query.timeout) rethrow;
      throw const NodeCommandException('LOCATION_TIMEOUT', 'no fix in time');
    }
  });

  Future<MotionActivities> _activity(
    MotionRange range,
    NodeInvocation invocation,
  ) {
    final period = _periodOf(range, NodeArea.motion);
    return _desk.pass(
      NodeArea.motion,
      invocation,
      LentAction.readMotion,
      (_, _) async {
        final spans = await _desk.phone.motion.activities(
          period,
          limit: range.limit,
        );
        final latest = spans.length > range.limit
            ? spans.sublist(spans.length - range.limit)
            : spans;
        return MotionActivities([
          for (final span in latest)
            (
              start: span.period.start,
              end: span.period.end,
              kinds: {
                switch (span.kind) {
                  phone.MotionKind.still => MotionKind.stationary,
                  phone.MotionKind.walking => MotionKind.walking,
                  phone.MotionKind.running => MotionKind.running,
                  phone.MotionKind.cycling => MotionKind.cycling,
                  phone.MotionKind.driving => MotionKind.automotive,
                },
              },
              confidence: MotionConfidence.unknown,
            ),
        ]);
      },
      from: period.start,
      to: period.end,
    );
  }

  Future<PedometerReading> _pedometer(
    MotionRange range,
    NodeInvocation invocation,
  ) {
    final period = _periodOf(range, NodeArea.pedometer);
    return _desk.pass(
      NodeArea.pedometer,
      invocation,
      LentAction.countSteps,
      (_, _) async => PedometerReading(
        start: period.start,
        end: period.end,
        steps: await _desk.phone.motion.steps(period),
      ),
      from: period.start,
      to: period.end,
    );
  }

  phone.Period _periodOf(MotionRange range, NodeArea area) {
    final now = _desk.clock.now();
    final end = _desk.local(range.end ?? now);
    final start = range.start == null
        ? _desk.zone.startOfDay(end)
        : _desk.local(range.start!);
    if (!end.isAfter(start) ||
        end.difference(start) > const Duration(days: 366)) {
      throw NodeCommandException(
        area == NodeArea.motion
            ? 'MOTION_RANGE_UNAVAILABLE'
            : 'PEDOMETER_RANGE_UNAVAILABLE',
        'endISO must be after startISO, and at most a year after it',
      );
    }
    return phone.Period(start, end);
  }
}
