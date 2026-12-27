import 'package:fc_hermes/fc_hermes.dart' show HealthEntry, HealthMetric;

import '../phone_tool.dart';

/// The most one entry can sensibly be, in the unit of its category.
double _most(HealthMetric metric) => switch (metric) {
  HealthMetric.weight => 700,
  HealthMetric.bodyFat => 100,
  HealthMetric.dietaryEnergy => 20000,
  HealthMetric.water => 20000,
  HealthMetric.sodium || HealthMetric.caffeine => 100000,
  HealthMetric.mindfulMinutes => 1440,
  _ => 5000,
};

/// The entries of `health` `log`, checked.
List<HealthEntry> healthEntries(Arguments args, Set<HealthMetric> loggable) {
  final list = args.list('entries', max: 20);
  if (list == null || list.isEmpty) {
    throw const PhoneToolError('"entries" is missing.');
  }
  return [
    for (final entry in list)
      if (entry case {'metric': final String name, 'value': final Object value})
        _entry(name, value, loggable)
      else
        throw const PhoneToolError(
          'Each entry needs a "metric" and a "value".',
        ),
  ];
}

HealthEntry _entry(String name, Object value, Set<HealthMetric> loggable) {
  final metric = HealthMetric.byName(name);
  if (metric == null || !metric.canLog || !loggable.contains(metric)) {
    throw PhoneToolError(
      'This phone cannot log "$name". It can log '
      '${loggable.map((m) => m.wireName).join(', ')}.',
    );
  }
  final number = switch (value) {
    final num number => number.toDouble(),
    final String text => double.tryParse(text),
    _ => null,
  };
  if (number == null ||
      !number.isFinite ||
      number <= 0 ||
      number > _most(metric)) {
    throw PhoneToolError(
      'The value of "$name" must be above 0 and at most '
      '${_most(metric).toStringAsFixed(0)} ${metric.unit}.',
    );
  }
  return HealthEntry(metric: metric, value: number);
}
