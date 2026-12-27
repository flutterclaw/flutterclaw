import 'package:fc_hermes/fc_hermes.dart' show HealthEntry, HealthMetric;

import '../phone/ability.dart';
import '../phone/body.dart';
import '../phone/phone_error.dart';
import '../phone/place.dart';
import 'fake_control.dart';

/// Health records in memory.
final class FakeHealth implements HealthRecords {
  FakeHealth(this._control);

  final FakeControl _control;

  @override
  Set<HealthMetric> readable = {...HealthMetric.values};

  @override
  Set<HealthMetric> loggable = {
    for (final metric in HealthMetric.values)
      if (metric.canLog) metric,
  };

  /// What the user shares already, and what they will not share when asked.
  Set<HealthMetric> sharedNow = {...HealthMetric.values};
  Set<HealthMetric> refused = {};

  final Map<HealthMetric, List<HealthSample>> measured = {};
  final List<SleepSpan> nights = [];
  final List<Workout> trainings = [];
  final List<({List<HealthEntry> entries, DateTime? at, String? food})> logged =
      [];

  void add(
    HealthMetric metric,
    DateTime start,
    double value, {
    DateTime? end,
    double? secondValue,
  }) => measured
      .putIfAbsent(metric, () => [])
      .add(
        HealthSample(
          start: start,
          end: end ?? start,
          value: value,
          secondValue: secondValue,
        ),
      );

  @override
  Future<Set<HealthMetric>> shared() async {
    await _control.enter(
      'health.shared',
      of: PhoneAbility.health,
      needsPermission: false,
    );
    return {...sharedNow};
  }

  @override
  Future<void> request({
    Set<HealthMetric> read = const {},
    Set<HealthMetric> log = const {},
  }) async {
    await _control.enter(
      'health.request',
      arguments: {'read': read, 'log': log},
      of: PhoneAbility.health,
      needsPermission: false,
    );
    sharedNow = {...sharedNow, ...read.difference(refused)};
  }

  Iterable<HealthSample> _within(HealthMetric metric, Period period) =>
      (measured[metric] ?? const []).where(
        (s) => !s.start.isBefore(period.start) && s.start.isBefore(period.end),
      );

  @override
  Future<List<double?>> totals(
    HealthMetric metric,
    List<Period> periods,
  ) async {
    await _control.enter(
      'health.totals',
      arguments: {'metric': metric, 'periods': periods},
      of: PhoneAbility.health,
    );
    return [
      for (final period in periods)
        _within(
          metric,
          period,
        ).fold<double?>(null, (sum, sample) => (sum ?? 0) + sample.value),
    ];
  }

  @override
  Future<List<HealthSample>> samples(
    HealthMetric metric,
    Period period, {
    int limit = 5000,
  }) async {
    await _control.enter(
      'health.samples',
      arguments: {'metric': metric, 'period': period},
      of: PhoneAbility.health,
    );
    final found = _within(metric, period).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    return found.length <= limit ? found : found.sublist(found.length - limit);
  }

  @override
  Future<List<SleepSpan>> sleep(Period period) async {
    await _control.enter(
      'health.sleep',
      arguments: {'period': period},
      of: PhoneAbility.health,
    );
    return [
      for (final span in nights)
        if (span.period.start.isBefore(period.end) &&
            span.period.end.isAfter(period.start))
          span,
    ];
  }

  @override
  Future<List<Workout>> workouts(Period period, {int limit = 60}) async {
    await _control.enter(
      'health.workouts',
      arguments: {'period': period},
      of: PhoneAbility.health,
    );
    final found = [
      for (final workout in trainings)
        if (!workout.period.start.isBefore(period.start) &&
            workout.period.start.isBefore(period.end))
          workout,
    ]..sort((a, b) => b.period.start.compareTo(a.period.start));
    return found.take(limit).toList();
  }

  @override
  Future<void> log(
    List<HealthEntry> entries, {
    DateTime? at,
    String? food,
  }) async {
    await _control.enter(
      'health.log',
      arguments: {'entries': entries, 'at': at, 'food': food},
      of: PhoneAbility.health,
    );
    if (entries.any((entry) => !loggable.contains(entry.metric))) {
      throw const PhoneFailed('This phone has no place for that category.');
    }
    logged.add((entries: entries, at: at, food: food));
  }
}

final class FakeMotion implements Motion {
  FakeMotion(this._control);

  final FakeControl _control;
  final List<MotionSpan> spans = [];
  final List<({DateTime at, int count})> counted = [];

  @override
  Future<List<MotionSpan>> activities(Period period, {int limit = 200}) async {
    await _control.enter(
      'motion.activities',
      arguments: {'period': period},
      of: PhoneAbility.motion,
    );
    final found = [
      for (final span in spans)
        if (span.period.start.isBefore(period.end) &&
            span.period.end.isAfter(period.start))
          span,
    ]..sort((a, b) => a.period.start.compareTo(b.period.start));
    return found.length <= limit ? found : found.sublist(found.length - limit);
  }

  @override
  Future<int?> steps(Period period) async {
    await _control.enter(
      'motion.steps',
      arguments: {'period': period},
      of: PhoneAbility.motion,
    );
    final found = counted.where(
      (c) => !c.at.isBefore(period.start) && c.at.isBefore(period.end),
    );
    return found.isEmpty ? null : found.fold<int>(0, (s, c) => s + c.count);
  }
}

final class FakeLocator implements Locator {
  FakeLocator(this._control);

  final FakeControl _control;

  /// Where the phone is. Null makes the search for it fail.
  Place? place = Place(
    latitude: 52.520008,
    longitude: 13.404954,
    accuracyMeters: 8,
    measuredAt: DateTime.utc(2027, 1, 4, 9),
  );

  @override
  Future<Place> current({
    bool isPrecise = true,
    Duration maxAge = const Duration(minutes: 1),
    Duration timeout = const Duration(seconds: 15),
  }) async {
    await _control.enter(
      'locator.current',
      arguments: {'isPrecise': isPrecise, 'maxAge': maxAge},
      of: PhoneAbility.location,
    );
    return place ??
        (throw const PhoneFailed('The position could not be measured.'));
  }
}
