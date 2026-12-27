/// Where each health category lives in HealthKit and in Health Connect.
library;

import 'package:fc_phone/fc_phone.dart' show HealthMetric;
import 'package:health/health.dart';

/// The types of the plugin that hold a category, and what turns their unit into
/// the one of the contract.
final class HealthSpec {
  const HealthSpec(this.types, {this.scale = 1});

  final List<HealthDataType> types;

  /// Multiplies what the plugin reports.
  final double scale;
}

const _workouts = HealthSpec([HealthDataType.WORKOUT]);

/// HealthKit keeps percentages as fractions and lengths and masses of food in
/// meters, liters and grams.
const _apple = <HealthMetric, HealthSpec>{
  HealthMetric.weight: HealthSpec([HealthDataType.WEIGHT]),
  HealthMetric.bodyFat: HealthSpec([
    HealthDataType.BODY_FAT_PERCENTAGE,
  ], scale: 100),
  HealthMetric.dietaryEnergy: HealthSpec([
    HealthDataType.DIETARY_ENERGY_CONSUMED,
  ]),
  HealthMetric.protein: HealthSpec([HealthDataType.DIETARY_PROTEIN_CONSUMED]),
  HealthMetric.carbohydrates: HealthSpec([
    HealthDataType.DIETARY_CARBS_CONSUMED,
  ]),
  HealthMetric.fat: HealthSpec([HealthDataType.DIETARY_FATS_CONSUMED]),
  HealthMetric.sugar: HealthSpec([HealthDataType.DIETARY_SUGAR]),
  HealthMetric.fiber: HealthSpec([HealthDataType.DIETARY_FIBER]),
  HealthMetric.sodium: HealthSpec([HealthDataType.DIETARY_SODIUM], scale: 1000),
  HealthMetric.caffeine: HealthSpec([
    HealthDataType.DIETARY_CAFFEINE,
  ], scale: 1000),
  HealthMetric.water: HealthSpec([HealthDataType.WATER], scale: 1000),
  HealthMetric.mindfulMinutes: HealthSpec([HealthDataType.MINDFULNESS]),
  HealthMetric.steps: HealthSpec([HealthDataType.STEPS]),
  HealthMetric.walkingRunningDistance: HealthSpec([
    HealthDataType.DISTANCE_WALKING_RUNNING,
  ]),
  HealthMetric.cyclingDistance: HealthSpec([HealthDataType.DISTANCE_CYCLING]),
  HealthMetric.flightsClimbed: HealthSpec([HealthDataType.FLIGHTS_CLIMBED]),
  HealthMetric.activeEnergy: HealthSpec([HealthDataType.ACTIVE_ENERGY_BURNED]),
  HealthMetric.restingEnergy: HealthSpec([HealthDataType.BASAL_ENERGY_BURNED]),
  HealthMetric.exerciseMinutes: HealthSpec([HealthDataType.EXERCISE_TIME]),
  HealthMetric.standMinutes: HealthSpec([
    HealthDataType.APPLE_STAND_TIME,
  ], scale: 1 / 60),
  HealthMetric.heartRate: HealthSpec([HealthDataType.HEART_RATE]),
  HealthMetric.restingHeartRate: HealthSpec([
    HealthDataType.RESTING_HEART_RATE,
  ]),
  HealthMetric.walkingHeartRate: HealthSpec([
    HealthDataType.WALKING_HEART_RATE,
  ]),
  HealthMetric.heartRateVariability: HealthSpec([
    HealthDataType.HEART_RATE_VARIABILITY_SDNN,
  ]),
  HealthMetric.vo2Max: HealthSpec([HealthDataType.VO2_MAX]),
  HealthMetric.respiratoryRate: HealthSpec([HealthDataType.RESPIRATORY_RATE]),
  HealthMetric.bloodOxygen: HealthSpec([
    HealthDataType.BLOOD_OXYGEN,
  ], scale: 100),
  HealthMetric.bloodPressure: HealthSpec([
    HealthDataType.BLOOD_PRESSURE_SYSTOLIC,
    HealthDataType.BLOOD_PRESSURE_DIASTOLIC,
  ]),
  HealthMetric.bloodGlucose: HealthSpec([HealthDataType.BLOOD_GLUCOSE]),
  HealthMetric.wristTemperature: HealthSpec([
    HealthDataType.SLEEP_WRIST_TEMPERATURE,
  ]),
  HealthMetric.leanBodyMass: HealthSpec([HealthDataType.LEAN_BODY_MASS]),
  HealthMetric.bodyMassIndex: HealthSpec([HealthDataType.BODY_MASS_INDEX]),
  HealthMetric.height: HealthSpec([HealthDataType.HEIGHT], scale: 100),
  HealthMetric.sleep: HealthSpec([
    HealthDataType.SLEEP_IN_BED,
    HealthDataType.SLEEP_AWAKE,
    HealthDataType.SLEEP_ASLEEP,
    HealthDataType.SLEEP_LIGHT,
    HealthDataType.SLEEP_DEEP,
    HealthDataType.SLEEP_REM,
  ]),
  HealthMetric.workouts: _workouts,
};

/// Only what the manifest asks to read. Health Connect has no walking distance
/// apart from all distance, and its heart rate variability is another measure
/// than the one of HealthKit, so it is left out.
const _android = <HealthMetric, HealthSpec>{
  HealthMetric.weight: HealthSpec([HealthDataType.WEIGHT]),
  HealthMetric.steps: HealthSpec([HealthDataType.STEPS]),
  HealthMetric.walkingRunningDistance: HealthSpec([
    HealthDataType.DISTANCE_DELTA,
  ]),
  HealthMetric.activeEnergy: HealthSpec([HealthDataType.ACTIVE_ENERGY_BURNED]),
  HealthMetric.heartRate: HealthSpec([HealthDataType.HEART_RATE]),
  HealthMetric.restingHeartRate: HealthSpec([
    HealthDataType.RESTING_HEART_RATE,
  ]),
  HealthMetric.bloodOxygen: HealthSpec([HealthDataType.BLOOD_OXYGEN]),
  HealthMetric.sleep: HealthSpec([
    HealthDataType.SLEEP_SESSION,
    HealthDataType.SLEEP_AWAKE,
    HealthDataType.SLEEP_AWAKE_IN_BED,
    HealthDataType.SLEEP_ASLEEP,
    HealthDataType.SLEEP_LIGHT,
    HealthDataType.SLEEP_DEEP,
    HealthDataType.SLEEP_REM,
  ]),
  HealthMetric.workouts: _workouts,
};

/// Categories that add up over a period.
const summedMetrics = {
  HealthMetric.steps,
  HealthMetric.walkingRunningDistance,
  HealthMetric.cyclingDistance,
  HealthMetric.flightsClimbed,
  HealthMetric.activeEnergy,
  HealthMetric.restingEnergy,
  HealthMetric.exerciseMinutes,
  HealthMetric.standMinutes,
  HealthMetric.mindfulMinutes,
  HealthMetric.dietaryEnergy,
  HealthMetric.protein,
  HealthMetric.carbohydrates,
  HealthMetric.fat,
  HealthMetric.sugar,
  HealthMetric.fiber,
  HealthMetric.sodium,
  HealthMetric.caffeine,
  HealthMetric.water,
};

/// What this system has a place for. Wrist temperature came with iOS 16.
Map<HealthMetric, HealthSpec> healthSpecs({
  required bool isAndroid,
  required String osVersion,
}) {
  if (isAndroid) return _android;
  final major = int.tryParse(osVersion.split('.').first.trim()) ?? 0;
  return {
    for (final MapEntry(:key, :value) in _apple.entries)
      if (key != HealthMetric.wristTemperature || major >= 16) key: value,
  };
}
