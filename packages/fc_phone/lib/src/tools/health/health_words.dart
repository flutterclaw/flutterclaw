import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:fc_hermes/fc_hermes.dart' show HealthEntry, HealthMetric;

/// The name of [metric] for people, the same as in the settings of the app.
String metricName(Phrases say, HealthMetric metric) => switch (metric) {
  HealthMetric.weight => say('Weight'),
  HealthMetric.bodyFat => say('Body fat'),
  HealthMetric.dietaryEnergy => say('Food energy'),
  HealthMetric.protein => say('Protein'),
  HealthMetric.carbohydrates => say('Carbohydrates'),
  HealthMetric.fat => say('Fat'),
  HealthMetric.sugar => say('Sugar'),
  HealthMetric.fiber => say('Fiber'),
  HealthMetric.sodium => say('Sodium'),
  HealthMetric.caffeine => say('Caffeine'),
  HealthMetric.water => say('Water'),
  HealthMetric.mindfulMinutes => say('Mindful minutes'),
  HealthMetric.steps => say('Steps'),
  HealthMetric.walkingRunningDistance => say('Walking and running distance'),
  HealthMetric.cyclingDistance => say('Cycling distance'),
  HealthMetric.flightsClimbed => say('Flights climbed'),
  HealthMetric.activeEnergy => say('Active energy'),
  HealthMetric.restingEnergy => say('Resting energy'),
  HealthMetric.exerciseMinutes => say('Exercise minutes'),
  HealthMetric.standMinutes => say('Stand minutes'),
  HealthMetric.heartRate => say('Heart rate'),
  HealthMetric.restingHeartRate => say('Resting heart rate'),
  HealthMetric.walkingHeartRate => say('Walking heart rate'),
  HealthMetric.heartRateVariability => say('Heart rate variability'),
  HealthMetric.vo2Max => say('Cardio fitness'),
  HealthMetric.respiratoryRate => say('Breathing rate'),
  HealthMetric.bloodOxygen => say('Blood oxygen'),
  HealthMetric.bloodPressure => say('Blood pressure'),
  HealthMetric.bloodGlucose => say('Blood sugar'),
  HealthMetric.wristTemperature => say('Wrist temperature'),
  HealthMetric.leanBodyMass => say('Lean body mass'),
  HealthMetric.bodyMassIndex => say('Body mass index'),
  HealthMetric.height => say('Height'),
  HealthMetric.sleep => say('Sleep'),
  HealthMetric.workouts => say('Workouts'),
};

/// The names of [metrics], in a list.
String metricNames(Phrases say, Iterable<HealthMetric> metrics) =>
    say.list(metrics.map((metric) => metricName(say, metric)));

/// `Weight: 81.5 kg`.
String entryLine(Phrases say, HealthEntry entry) {
  final HealthEntry(:metric, :value) = entry;
  final count = {'count': value};
  return say('{name}: {amount}', {
    'name': metricName(say, metric),
    'amount': switch (metric.unit) {
      'kg' => say('{count} kg', count),
      'g' => say('{count} g', count),
      'mg' => say('{count} mg', count),
      'mL' => say('{count} mL', count),
      'kcal' => say('{count} kcal', count),
      'min' => say('{count} min', count),
      '%' => say('{count} %', count),
      _ => '${count['count']}',
    },
  });
}
