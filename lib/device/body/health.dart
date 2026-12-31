import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:health/health.dart';

import '../permissions/guard.dart';
import 'health_access.dart';
import 'health_catalog.dart';
import 'health_mapping.dart';
import 'health_store.dart';
import 'health_writing.dart';

/// HealthKit and Health Connect, over the health plugin.
final class DeviceHealth implements HealthRecords {
  DeviceHealth({
    required this._store,
    required this._access,
    required this._specs,
    required this._abilities,
    required this._isOnScreen,
    required this._onAsked,
    this._clock = const SystemClock(),
  });

  final HealthStore _store;
  final HealthAccess _access;
  final Map<HealthMetric, HealthSpec> _specs;
  final Set<PhoneAbility> _abilities;
  final bool Function() _isOnScreen;

  /// Called after the user saw the page of the system.
  final Future<void> Function() _onAsked;
  final Clock _clock;

  /// The system shows one page at a time.
  final _asking = Mutex();

  bool get _isAvailable => _abilities.contains(PhoneAbility.health);

  @override
  Set<HealthMetric> get readable => _isAvailable ? _specs.keys.toSet() : {};

  @override
  Set<HealthMetric> get loggable => _isAvailable ? _access.loggable : {};

  @override
  Future<Set<HealthMetric>> shared() =>
      _run('read what is shared', _access.shared);

  @override
  Future<void> request({
    Set<HealthMetric> read = const {},
    Set<HealthMetric> log = const {},
  }) => _run('ask for health data', () async {
    if (!_isOnScreen()) {
      throw const PhoneUnavailable(
        Obstacle.needsScreen,
        'The app has to be open to ask for health data.',
        toAllow: PhoneAbility.health,
      );
    }
    await _asking.run(() => _access.ask(read, log));
    await _onAsked();
  });

  @override
  Future<List<double?>> totals(HealthMetric metric, List<Period> periods) =>
      _run('add up health data', () async {
        final spec = _readable(metric);
        if (!summedMetrics.contains(metric)) {
          throw PhoneFailed('${metric.wireName} does not add up over time.');
        }
        await _access.checkAvailable();
        final totals = <double?>[];
        // One after the other: Health Connect limits how often it is asked.
        while (totals.length < periods.length) {
          totals.addAll(
            await _totals(spec, _evenRun(periods.skip(totals.length))),
          );
        }
        return totals;
      });

  /// The first of [periods] with those after it that follow without a gap and
  /// are as long. One question answers them all.
  static List<Period> _evenRun(Iterable<Period> periods) {
    final length = _length(periods.first);
    final run = [periods.first];
    if (length <= Duration.zero || length.inMilliseconds % 1000 != 0) {
      return run;
    }
    for (final period in periods.skip(1)) {
      if (!period.start.isAtSameMomentAs(run.last.end) ||
          _length(period) != length) {
        break;
      }
      run.add(period);
    }
    return run;
  }

  static Duration _length(Period period) => period.end.difference(period.start);

  Future<List<double?>> _totals(HealthSpec spec, List<Period> run) async {
    final totals = List<double?>.filled(run.length, null);
    final start = run.first.start;
    final length = _length(run.first);
    if (length <= Duration.zero) return totals;
    final points = await _store.intervals(
      spec.types.single,
      start,
      run.last.end,
      (length.inMilliseconds / 1000).ceil(),
    );
    for (final point in points) {
      if (point.dateFrom.isBefore(start)) continue;
      final index =
          point.dateFrom.difference(start).inMilliseconds ~/
          length.inMilliseconds;
      // HealthKit may add a bucket that starts where the last period ends.
      if (index >= run.length) continue;
      final value = numberOf(point);
      if (value != null) {
        totals[index] = (totals[index] ?? 0) + value * spec.scale;
      }
    }
    return totals;
  }

  @override
  Future<List<HealthSample>> samples(
    HealthMetric metric,
    Period period, {
    int limit = 5000,
  }) => _run('read health data', () async {
    final spec = _readable(metric);
    if (metric == HealthMetric.sleep || metric == HealthMetric.workouts) {
      throw PhoneFailed('${metric.wireName} is not a list of measurements.');
    }
    if (limit <= 0 || !period.end.isAfter(period.start)) return [];
    await _access.checkAvailable();
    final samples = samplesOf(
      await _store.points(spec.types, period.start, period.end, limit: limit),
      scale: spec.scale,
    );
    return samples.length <= limit
        ? samples
        : samples.sublist(samples.length - limit);
  });

  /// How far back a night can have begun.
  static const _night = Duration(hours: 24);

  @override
  Future<List<SleepSpan>> sleep(Period period) => _run('read sleep', () async {
    final spec = _readable(HealthMetric.sleep);
    if (!period.end.isAfter(period.start)) return [];
    await _access.checkAvailable();
    return sleepOf(
      await _store.points(
        spec.types,
        period.start.subtract(_night),
        period.end,
      ),
      period,
    );
  });

  @override
  Future<List<Workout>> workouts(Period period, {int limit = 60}) => _run(
    'read workouts',
    () async {
      final spec = _readable(HealthMetric.workouts);
      if (limit <= 0 || !period.end.isAfter(period.start)) return [];
      await _access.checkAvailable();
      return workoutsOf(
        await _store.points(spec.types, period.start, period.end, limit: limit),
        limit: limit,
      );
    },
  );

  @override
  Future<void> log(List<HealthEntry> entries, {DateTime? at, String? food}) =>
      _run('save health data', () async {
        if (entries.isEmpty) return;
        final writable = loggable;
        for (final entry in entries) {
          if (!writable.contains(entry.metric)) {
            throw PhoneUnavailable(
              Obstacle.unsupported,
              'This phone cannot write ${entry.metric.wireName}.',
            );
          }
        }
        await _access.checkAvailable();
        await writeHealth(
          _store,
          entries,
          at: at ?? _clock.now().toLocal(),
          food: food,
        );
      });

  HealthSpec _readable(HealthMetric metric) {
    final spec = _specs[metric];
    if (spec != null) return spec;
    throw PhoneUnavailable(
      Obstacle.unsupported,
      'This phone has no place for ${metric.wireName}.',
    );
  }

  Future<T> _run<T>(String what, Future<T> Function() call) =>
      guard(what, () async {
        requireAbility(_abilities, PhoneAbility.health);
        try {
          return await call();
        } on HealthException catch (error) {
          throw _failure(what, error.errorCode);
        } on UnsupportedError {
          throw const PhoneUnavailable(
            Obstacle.unsupported,
            'Health data is not available on this phone.',
          );
        }
      });

  Exception _failure(String what, HealthErrorCode code) => switch (code) {
    // Health Connect refuses everything while the app is in the background.
    HealthErrorCode.permissionDenied when !_isOnScreen() =>
      const PhoneUnavailable(
        Obstacle.needsScreen,
        'The app can only read health data while it is open. Ask the user to '
        'open FlutterClaw and try again.',
      ),
    HealthErrorCode.permissionDenied => const PhoneUnavailable(
      Obstacle.notAllowed,
      'The user does not share this health data with the app. They can change '
      'that in the settings of their health data.',
    ),
    HealthErrorCode.deviceLocked => const PhoneUnavailable(
      Obstacle.needsScreen,
      'Health data can only be read while the phone is unlocked. Ask the user '
      'to unlock it and then to ask you again: you will not try again by '
      'yourself.',
    ),
    HealthErrorCode.notSupported => PhoneUnavailable(
      Obstacle.unsupported,
      'This phone cannot $what.',
    ),
    HealthErrorCode.rateLimitExceeded => PhoneFailed(
      'The phone could not $what because it was asked too often. Try again in '
      'a few minutes.',
    ),
    HealthErrorCode.unavailable => PhoneFailed(
      'The phone could not $what because its health data is busy. Try again in '
      'a minute.',
    ),
    HealthErrorCode.dataTooLarge => PhoneFailed(
      'The phone could not $what because that is too much at once. Ask for a '
      'shorter time.',
    ),
    _ => PhoneFailed('The phone could not $what.'),
  };
}
