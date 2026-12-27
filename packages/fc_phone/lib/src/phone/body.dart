import 'package:fc_hermes/fc_hermes.dart' show HealthEntry, HealthMetric;
import 'package:meta/meta.dart';

/// HealthKit or Health Connect. The categories and their units are those of
/// Hermes, which knows them all.
abstract interface class HealthRecords {
  /// Categories this phone has a place for.
  Set<HealthMetric> get readable;
  Set<HealthMetric> get loggable;

  /// The categories the user shares with this app, as far as the system tells:
  /// Apple does not say which ones may be read.
  Future<Set<HealthMetric>> shared();

  /// Asks for these categories. The system shows a page of its own.
  Future<void> request({
    Set<HealthMetric> read = const {},
    Set<HealthMetric> log = const {},
  });

  /// The sum of a category that adds up, such as steps, for every period.
  ///
  /// Distances are in meters, energy in kcal, exercise, standing and mindful
  /// time in minutes, steps and floors are counts, and what can be logged is in
  /// the unit of the category.
  ///
  /// The system adds them, because it counts nothing twice when a watch and the
  /// phone measured the same. Null means that nothing was measured.
  Future<List<double?>> totals(HealthMetric metric, List<Period> periods);

  /// Single measurements, from old to new; the latest [limit] of them.
  Future<List<HealthSample>> samples(
    HealthMetric metric,
    Period period, {
    int limit = 5000,
  });

  Future<List<SleepSpan>> sleep(Period period);

  /// From new to old.
  Future<List<Workout>> workouts(Period period, {int limit = 60});

  /// [food] names what the nutrients of a meal belong to.
  Future<void> log(List<HealthEntry> entries, {DateTime? at, String? food});
}

@immutable
final class Period {
  const Period(this.start, this.end);

  final DateTime start;

  /// The first moment after it.
  final DateTime end;
}

@immutable
final class HealthSample {
  const HealthSample({
    required this.start,
    required this.end,
    required this.value,
    this.secondValue,
  });

  final DateTime start;
  final DateTime end;

  /// In the unit people use for the category: bpm, %, kg, cm, mmHg, mg/dL, °C.
  final double value;

  /// Diastolic blood pressure.
  final double? secondValue;
}

enum SleepKind { inBed, awake, asleep, core, deep, rem }

@immutable
final class SleepSpan {
  const SleepSpan({required this.period, required this.kind, this.source});

  final Period period;
  final SleepKind kind;

  /// The app or watch that noticed it. Several can report the same night.
  final String? source;
}

@immutable
final class Workout {
  const Workout({
    required this.period,
    required this.kind,
    this.energyKcal,
    this.distanceMeters,
  });

  final Period period;

  /// In English and small letters, such as `outdoor run`.
  final String kind;
  final double? energyKcal;
  final double? distanceMeters;
}

/// What the motion sensors remember, about a week on most phones.
abstract interface class Motion {
  /// From old to new.
  Future<List<MotionSpan>> activities(Period period, {int limit = 200});

  /// Null when the phone did not count.
  Future<int?> steps(Period period);
}

enum MotionKind { still, walking, running, cycling, driving }

@immutable
final class MotionSpan {
  const MotionSpan(this.period, this.kind);

  final Period period;
  final MotionKind kind;
}
