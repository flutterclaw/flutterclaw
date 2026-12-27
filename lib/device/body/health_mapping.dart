/// Data points of the health plugin as the records of the contract.
library;

import 'package:fc_phone/fc_phone.dart';
import 'package:health/health.dart';

double? numberOf(HealthDataPoint point) => switch (point.value) {
  NumericHealthValue(:final numericValue) => numericValue.toDouble(),
  _ => null,
};

/// From old to new. The two numbers of a blood pressure come as two points of
/// the same moment.
List<HealthSample> samplesOf(
  List<HealthDataPoint> points, {
  required double scale,
}) {
  final diastolic = {
    for (final point in points)
      if (point.type == HealthDataType.BLOOD_PRESSURE_DIASTOLIC)
        (point.dateFrom, point.dateTo): numberOf(point),
  };
  final samples = [
    for (final point in points)
      if (point.type != HealthDataType.BLOOD_PRESSURE_DIASTOLIC)
        if (numberOf(point) case final value?)
          HealthSample(
            start: point.dateFrom.toLocal(),
            end: point.dateTo.toLocal(),
            value: value * scale,
            secondValue: point.type == HealthDataType.BLOOD_PRESSURE_SYSTOLIC
                ? diastolic[(point.dateFrom, point.dateTo)]
                : null,
          ),
  ];
  return samples..sort((a, b) => a.start.compareTo(b.start));
}

SleepKind? _sleepKind(HealthDataType type) => switch (type) {
  HealthDataType.SLEEP_IN_BED ||
  HealthDataType.SLEEP_SESSION => SleepKind.inBed,
  HealthDataType.SLEEP_AWAKE ||
  HealthDataType.SLEEP_AWAKE_IN_BED => SleepKind.awake,
  HealthDataType.SLEEP_ASLEEP => SleepKind.asleep,
  HealthDataType.SLEEP_LIGHT => SleepKind.core,
  HealthDataType.SLEEP_DEEP => SleepKind.deep,
  HealthDataType.SLEEP_REM => SleepKind.rem,
  _ => null,
};

/// The spans that touch [period], by their start.
List<SleepSpan> sleepOf(List<HealthDataPoint> points, Period period) {
  final spans = [
    for (final point in points)
      if (_sleepKind(point.type) case final kind?
          when point.dateTo.isAfter(period.start) &&
              point.dateFrom.isBefore(period.end))
        SleepSpan(
          period: Period(point.dateFrom.toLocal(), point.dateTo.toLocal()),
          kind: kind,
          source: point.sourceName.isEmpty ? null : point.sourceName,
        ),
  ];
  return spans..sort((a, b) => a.period.start.compareTo(b.period.start));
}

/// From new to old, at most [limit].
List<Workout> workoutsOf(List<HealthDataPoint> points, {required int limit}) {
  final workouts = [
    for (final point in points)
      if (point.value case final WorkoutHealthValue workout)
        Workout(
          period: Period(point.dateFrom.toLocal(), point.dateTo.toLocal()),
          kind: workout.workoutActivityType.name.toLowerCase().replaceAll(
            '_',
            ' ',
          ),
          energyKcal: workout.totalEnergyBurned?.toDouble(),
          distanceMeters: workout.totalDistance?.toDouble(),
        ),
  ]..sort((a, b) => b.period.start.compareTo(a.period.start));
  return workouts.take(limit).toList();
}
