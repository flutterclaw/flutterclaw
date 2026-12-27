import 'package:fc_hermes/fc_hermes.dart' show HealthMetric;

/// Categories that add up over time. The others are measured at moments.
bool isSummed(HealthMetric metric) => switch (metric) {
  HealthMetric.steps ||
  HealthMetric.walkingRunningDistance ||
  HealthMetric.cyclingDistance ||
  HealthMetric.flightsClimbed ||
  HealthMetric.activeEnergy ||
  HealthMetric.restingEnergy ||
  HealthMetric.exerciseMinutes ||
  HealthMetric.standMinutes ||
  HealthMetric.dietaryEnergy ||
  HealthMetric.protein ||
  HealthMetric.carbohydrates ||
  HealthMetric.fat ||
  HealthMetric.sugar ||
  HealthMetric.fiber ||
  HealthMetric.sodium ||
  HealthMetric.caffeine ||
  HealthMetric.water ||
  HealthMetric.mindfulMinutes => true,
  _ => false,
};

/// The unit `HealthRecords` gives the values of [metric] in.
String unitOf(HealthMetric metric) =>
    metric.unit ??
    switch (metric) {
      HealthMetric.steps || HealthMetric.flightsClimbed => 'count',
      HealthMetric.walkingRunningDistance ||
      HealthMetric.cyclingDistance => 'm',
      HealthMetric.activeEnergy || HealthMetric.restingEnergy => 'kcal',
      HealthMetric.exerciseMinutes || HealthMetric.standMinutes => 'min',
      HealthMetric.heartRate ||
      HealthMetric.restingHeartRate ||
      HealthMetric.walkingHeartRate => 'bpm',
      HealthMetric.heartRateVariability => 'ms',
      HealthMetric.vo2Max => 'mL/kg/min',
      HealthMetric.respiratoryRate => 'breaths/min',
      HealthMetric.bloodOxygen => '%',
      HealthMetric.bloodPressure => 'mmHg',
      HealthMetric.bloodGlucose => 'mg/dL',
      HealthMetric.wristTemperature => '°C',
      HealthMetric.leanBodyMass => 'kg',
      HealthMetric.bodyMassIndex => 'kg/m2',
      HealthMetric.height => 'cm',
      _ => 'h',
    };

/// Two decimals are more than any sensor of a phone knows.
double? rounded(double? value) =>
    value == null ? null : (value * 100).roundToDouble() / 100;
