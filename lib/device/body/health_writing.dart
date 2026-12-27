/// Writes what was eaten, weighed or meditated.
library;

import 'package:fc_phone/fc_phone.dart';
import 'package:health/health.dart';

import 'health_store.dart';

const _nutrients = {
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

/// Saves [entries] at the time [at]. The nutrients become one meal named
/// [food]. A meditation ends at [at].
Future<void> writeHealth(
  HealthStore store,
  List<HealthEntry> entries, {
  required DateTime at,
  String? food,
}) async {
  // HealthKit raises an exception, which ends the app, for some bad values.
  entries.forEach(_check);
  final meal = <HealthMetric, double>{};
  for (final entry in entries) {
    if (_nutrients.contains(entry.metric)) {
      meal.update(
        entry.metric,
        (sum) => sum + entry.value,
        ifAbsent: () => entry.value,
      );
    }
  }
  final saved = <String>[];
  Future<void> save(String what, Future<bool> Function() write) async {
    if (await write()) {
      saved.add(what);
      return;
    }
    throw PhoneFailed(
      'The phone did not save $what. The user may not allow writing it.'
      '${saved.isEmpty ? '' : ' Already saved: ${saved.join(', ')}.'}',
    );
  }

  if (meal.isNotEmpty) {
    double? grams(HealthMetric metric) =>
        meal[metric] == null ? null : meal[metric]! / 1000;
    final name = food?.trim();
    await save(
      'the meal',
      () => store.writeMeal(
        at: at,
        name: name == null || name.isEmpty ? null : name,
        energy: meal[HealthMetric.dietaryEnergy],
        protein: meal[HealthMetric.protein],
        carbohydrates: meal[HealthMetric.carbohydrates],
        fat: meal[HealthMetric.fat],
        sugar: meal[HealthMetric.sugar],
        fiber: meal[HealthMetric.fiber],
        sodium: grams(HealthMetric.sodium),
        caffeine: grams(HealthMetric.caffeine),
        water: meal[HealthMetric.water],
      ),
    );
  }
  for (final entry in entries) {
    switch (entry.metric) {
      case HealthMetric.weight:
        await save(
          'the weight',
          () => store.write(HealthDataType.WEIGHT, entry.value, at),
        );
      case HealthMetric.bodyFat:
        await save(
          'the body fat',
          () => store.write(
            HealthDataType.BODY_FAT_PERCENTAGE,
            entry.value / 100,
            at,
          ),
        );
      case HealthMetric.mindfulMinutes:
        final length = Duration(seconds: (entry.value * 60).round());
        await save(
          'the meditation',
          () => store.writeMindfulness(at.subtract(length), at),
        );
      default:
        break;
    }
  }
}

void _check(HealthEntry entry) {
  final value = entry.value;
  final isValid =
      value.isFinite &&
      switch (entry.metric) {
        HealthMetric.weight => value > 0 && value < 1000,
        HealthMetric.bodyFat => value > 0 && value <= 100,
        HealthMetric.mindfulMinutes => value >= 1 && value <= 24 * 60,
        _ => value >= 0 && value < 1000000,
      };
  if (isValid) return;
  throw PhoneFailed('$value is not a possible ${entry.metric.wireName}.');
}
