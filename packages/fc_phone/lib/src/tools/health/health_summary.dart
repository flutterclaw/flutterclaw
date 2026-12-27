import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart'
    show HealthInterval, HealthMetric, HealthSummaryData;

import '../../phone/body.dart';
import '../support/local_zone.dart';
import '../support/tool_error.dart';
import 'health_metrics.dart';
import 'health_periods.dart';
import 'health_sleep.dart';

/// Turns what [HealthRecords] holds into the summary Hermes promises to its
/// models: totals, averages, sleep and workouts per hour, day, week or month.
final class HealthSummary {
  const HealthSummary(this.records, {this.zone = LocalZone.system});

  final HealthRecords records;
  final LocalZone zone;

  static const int _maxSamples = 5000;
  static const Duration _shortest = Duration(minutes: 30);
  static const int _maxNights = 62;

  /// The longest range. Hermes tells its models the same, and with it all
  /// categories together still fit into one answer.
  static Duration _longestBy(HealthInterval interval) => Duration(
    days: switch (interval) {
      HealthInterval.hour => 4,
      HealthInterval.day => 92,
      HealthInterval.week || HealthInterval.month => 731,
    },
    // The clocks can have changed.
    hours: 1,
  );

  /// How the range is divided: as [asked], or else by day up to 92 days and by
  /// week from then on.
  ///
  /// Throws [PhoneToolError] for a range that cannot be read.
  static HealthInterval intervalFor(
    DateTime start,
    DateTime end, [
    HealthInterval? asked,
  ]) {
    final length = end.difference(start);
    if (length <= Duration.zero) {
      throw const PhoneToolError('The end must be after the start.');
    }
    final interval =
        asked ??
        (length <= _longestBy(HealthInterval.day)
            ? HealthInterval.day
            : HealthInterval.week);
    if (length > _longestBy(interval)) {
      throw const PhoneToolError(
        'The range is too long: at most 4 days by hour, 92 days by day and two '
        'years by week or month.',
      );
    }
    return interval;
  }

  /// [end] is the first moment after the range. A category without data has
  /// null values, never zero.
  ///
  /// Throws what [intervalFor] and the records throw, and [CancelledException].
  Future<HealthSummaryData> read({
    required DateTime start,
    required DateTime end,
    required Set<HealthMetric> metrics,
    HealthInterval? interval,
    CancelToken? cancel,
  }) async {
    final token = cancel ?? CancelToken.never;
    final step = intervalFor(start, end, interval);
    final periods = periodsOf(start, end, step, zone);
    final range = Period(start, end);
    final result = <String, Object?>{};
    for (final metric in HealthMetric.values) {
      if (!metrics.contains(metric)) continue;
      token.throwIfCancelled();
      result[metric.wireName] = await token.race(switch (metric) {
        HealthMetric.sleep => _sleep(range, periods, step),
        HealthMetric.workouts => _workouts(range),
        _ when isSummed(metric) => _summed(metric, periods),
        _ => _measured(metric, range, periods, token),
      });
    }
    return HealthSummaryData(
      buckets: [
        for (final period in periods) (start: period.start, end: period.end),
      ],
      metrics: result,
    );
  }

  Future<Map<String, Object?>> _summed(
    HealthMetric metric,
    List<Period> periods,
  ) async {
    final values = await records.totals(metric, periods);
    final measured = values.nonNulls;
    return {
      'unit': unitOf(metric),
      'total': rounded(
        measured.isEmpty ? null : measured.reduce((a, b) => a + b),
      ),
      'series': [for (final value in values) rounded(value)],
    };
  }

  Future<Map<String, Object?>> _measured(
    HealthMetric metric,
    Period range,
    List<Period> periods,
    CancelToken cancel,
  ) async {
    final samples = <HealthSample>[];
    await _collect(metric, range, samples, cancel);
    Map<String, Object?> figures(double? Function(HealthSample) of) {
      final measured = [
        for (final sample in samples)
          if (of(sample) != null) (at: sample.start, value: of(sample)!),
      ]..sort((a, b) => a.at.compareTo(b.at));
      double? average(Iterable<double> values) => values.isEmpty
          ? null
          : rounded(values.reduce((a, b) => a + b) / values.length);
      var next = 0;
      final series = <double?>[];
      for (final period in periods) {
        final inside = <double>[];
        while (next < measured.length &&
            measured[next].at.isBefore(period.end)) {
          if (!measured[next].at.isBefore(period.start)) {
            inside.add(measured[next].value);
          }
          next++;
        }
        series.add(average(inside));
      }
      final values = measured.map((m) => m.value);
      return {
        'unit': unitOf(metric),
        'average': average(values),
        'minimum': rounded(
          values.isEmpty ? null : values.reduce((a, b) => a < b ? a : b),
        ),
        'maximum': rounded(
          values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b),
        ),
        'latest': measured.isEmpty
            ? null
            : {
                'value': rounded(measured.last.value),
                'date': zone.text(measured.last.at),
              },
        'series': series,
      };
    }

    if (metric != HealthMetric.bloodPressure) {
      return figures((sample) => sample.value);
    }
    return {
      'systolic': figures((sample) => sample.value),
      'diastolic': figures((sample) => sample.secondValue),
    };
  }

  /// Adds all samples that start in [period]. The records give only the latest
  /// of many, so then each half is asked for.
  Future<void> _collect(
    HealthMetric metric,
    Period period,
    List<HealthSample> into,
    CancelToken cancel,
  ) async {
    cancel.throwIfCancelled();
    final found = await records.samples(metric, period, limit: _maxSamples);
    final length = period.end.difference(period.start);
    if (found.length >= _maxSamples && length > _shortest) {
      final middle = period.start.add(length ~/ 2);
      await _collect(metric, Period(period.start, middle), into, cancel);
      await _collect(metric, Period(middle, period.end), into, cancel);
      return;
    }
    // One that only reaches into the period belongs to the one before.
    into.addAll([
      for (final sample in found)
        if (!sample.start.isBefore(period.start) &&
            sample.start.isBefore(period.end))
          sample,
    ]);
  }

  Future<Map<String, Object?>> _sleep(
    Period range,
    List<Period> periods,
    HealthInterval interval,
  ) async {
    // A night starts the evening before the day it belongs to, and one that
    // ends later must not look as if it ended at the edge of the range.
    final spans = await records.sleep(
      Period(
        range.start.subtract(const Duration(hours: 24)),
        range.end.add(const Duration(hours: 18)),
      ),
    );
    final nights = nightsOf(
      spans,
      after: range.start,
      until: range.end,
      zone: zone,
    );
    double? sum(Iterable<double?> values) {
      final measured = values.nonNulls;
      return measured.isEmpty ? null : measured.reduce((a, b) => a + b);
    }

    final totals = {
      for (final kind in SleepKind.values)
        kind: sum(nights.map((night) => night.hours[kind])),
    };
    final slept = nights.map((night) => night.hours[SleepKind.asleep]).nonNulls;
    return {
      'unit': 'h',
      ...Night.named(totals),
      'average_asleep': rounded(
        slept.isEmpty ? null : slept.reduce((a, b) => a + b) / slept.length,
      ),
      if (interval != HealthInterval.hour)
        'series': [
          for (final period in periods)
            rounded(
              sum([
                for (final night in nights)
                  if (night.to.isAfter(period.start) &&
                      !night.to.isAfter(period.end))
                    night.hours[SleepKind.asleep],
              ]),
            ),
        ],
      'nights': [
        for (final night in nights.skip(
          nights.length > _maxNights ? nights.length - _maxNights : 0,
        ))
          night.toJson(zone),
      ],
    };
  }

  Future<List<Object?>> _workouts(Period range) async {
    final workouts = await records.workouts(range);
    return [
      for (final workout in workouts.take(60))
        {
          'start': zone.text(workout.period.start),
          'activity_type': workout.kind,
          'duration_minutes': workout.period.end
              .difference(workout.period.start)
              .inMinutes,
          'energy_kcal': ?rounded(workout.energyKcal),
          'distance_m': ?rounded(workout.distanceMeters),
        },
    ];
  }
}
