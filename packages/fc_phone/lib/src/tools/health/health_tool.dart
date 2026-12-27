import 'package:fc_hermes/fc_hermes.dart'
    show HealthEntry, HealthInterval, HealthMetric;
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'health_entries.dart';
import 'health_summary.dart';

/// HealthKit or Health Connect.
final class HealthTool extends PhoneTool {
  const HealthTool();

  /// What is read when nothing is named.
  static const Set<HealthMetric> _usual = {
    HealthMetric.steps,
    HealthMetric.activeEnergy,
    HealthMetric.exerciseMinutes,
    HealthMetric.heartRate,
    HealthMetric.restingHeartRate,
    HealthMetric.weight,
    HealthMetric.sleep,
    HealthMetric.workouts,
  };

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.health)) return null;
    final refusal = refusalOf(phone, PhoneAbility.health);
    final loggable = [
      for (final metric in HealthMetric.values)
        if (phone.health.loggable.contains(metric) && metric.canLog)
          '${metric.wireName} (${metric.unit})',
    ];
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      actionRisks: const {
        'summary': ToolRisk.readPrivate,
        'log': ToolRisk.write,
      },
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'health',
        toolset: 'personal',
        risk: ToolRisk.write,
        description:
            'Health data of this phone. summary gives totals, averages, sleep '
            'and workouts from start to end (the last 7 days if neither), with '
            'a series per interval; null means nothing was measured. log adds '
            'entries${loggable.isEmpty ? '' : ': ${loggable.join(', ')}'}.',
        parameters: schema(
          {
            'action': action(const ['summary', 'log']),
            'start': string('Date or time'),
            'end': string('Date (inclusive) or time'),
            'metrics': array(
              choice([for (final m in phone.health.readable) m.wireName]),
              'summary: default the common ones',
            ),
            'interval': choice(const [
              'hour',
              'day',
              'week',
              'month',
            ], 'hour up to 4 days, day up to 92'),
            'entries': array(
              schema(
                {'metric': string(), 'value': number()},
                required: ['metric', 'value'],
              ),
              'log: 1 to 20',
            ),
            'date': string('log: when, default now'),
            'food': string('log: what the nutrients belong to'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final action = request.arguments.choice('action', const ['summary', 'log']);
    return action == 'log' ? _log(request) : _summary(request);
  }

  static ({DateTime start, DateTime end}) _period(ToolRequest request) {
    final args = request.arguments;
    final zone = request.zone;
    final now = zone.dateTime(request.clock.now());
    final startArg = args.moment('start');
    final endArg = args.moment('end');
    final start = startArg?.instant ?? zone.startOfDay(now, -6);
    final end = endArg == null
        ? now
        : (endArg.isDate ? zone.startOfDay(endArg.instant, 1) : endArg.instant);
    return (start: start, end: end);
  }

  Future<ToolResult> _summary(ToolRequest request) async {
    final args = request.arguments;
    final zone = request.zone;
    final records = request.phone.health;
    final (:start, :end) = _period(request);
    final interval = HealthSummary.intervalFor(
      start,
      end,
      args.has('interval')
          ? HealthInterval.values.byName(
              args.choice('interval', HealthInterval.values.asNameMap().keys),
            )
          : null,
    );
    final named = _metrics(args);
    final asked = named ?? _usual;
    final possible = asked.intersection(records.readable);
    if (possible.isEmpty) {
      throw const PhoneToolError('This phone has none of these categories.');
    }
    await request.need(PhoneAbility.health);
    var shared = await request.wait(records.shared());
    final missing = possible.difference(shared);
    if (missing.isNotEmpty) {
      if (request.phone.isOnScreen) {
        await request.wait(records.request(read: missing));
        shared = await request.wait(records.shared());
      } else if (missing.length == possible.length) {
        request.needScreen('Asking the user for health data');
      }
    }
    final metrics = possible.intersection(shared);
    if (metrics.isEmpty) {
      throw const PhoneToolError(
        'The user does not share these health categories with the app. They '
        'can change that in the health settings of the phone.',
      );
    }
    final data = await HealthSummary(records, zone: zone).read(
      start: start,
      end: end,
      metrics: metrics,
      interval: interval,
      cancel: request.cancel,
    );
    final withheld = [
      for (final metric in (named ?? const <HealthMetric>{}))
        if (!metrics.contains(metric)) metric.wireName,
    ];
    return answer({
      'interval': interval.name,
      // Dates say enough for whole days and keep the answer short.
      'buckets': [
        for (final (:start, end: _) in data.buckets)
          interval == HealthInterval.hour ? zone.text(start) : zone.day(start),
      ],
      'metrics': data.metrics,
      'not_available': withheld.isEmpty ? null : withheld,
    }, summary: 'Health summary');
  }

  Future<ToolResult> _log(ToolRequest request) async {
    final args = request.arguments;
    final records = request.phone.health;
    final entries = healthEntries(args, records.loggable);
    final date = args.moment('date');
    final now = request.clock.now();
    final at = date?.instant ?? request.zone.dateTime(now);
    if (at.isAfter(now.add(const Duration(days: 1)))) {
      throw const PhoneToolError('"date" must not be in the future.');
    }
    final food = args.text('food', max: 200);
    await request.need(PhoneAbility.health);
    if (request.phone.isOnScreen) {
      await request.wait(
        records.request(log: {for (final entry in entries) entry.metric}),
      );
    }
    await request.wait(records.log(entries, at: at, food: food));
    return answer({
      'logged': [
        for (final HealthEntry(:metric, :value) in entries)
          {'metric': metric.wireName, 'value': value, 'unit': metric.unit},
      ],
      'at': request.zone.text(at),
    }, summary: 'Health logged');
  }

  static Set<HealthMetric>? _metrics(Arguments args) {
    final names = args.texts('metrics', max: 50, maxLength: 50);
    if (names == null || names.isEmpty) return null;
    return {
      for (final name in names)
        HealthMetric.byName(name) ??
            (throw PhoneToolError('There is no health category "$name".')),
    };
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final zone = request.zone;
    final action = args.choice('action', const ['summary', 'log']);
    if (action == 'log') {
      final entries = healthEntries(args, request.phone.health.loggable);
      final at = args.moment('date')?.instant ?? request.clock.now();
      return card(
        'Add to your health data',
        operation: action,
        explanation: 'It adds this to the health data of the phone.',
        lines: [
          for (final HealthEntry(:metric, :value) in entries)
            '${_inWords(metric)}: ${_plain(value)} ${metric.unit}',
          detail('Food', args.text('food', max: 200)),
          'When: ${shownTime(at, zone)}',
        ],
        canBeUndone: true,
        always: (scope: 'log', label: 'adding to your health data'),
      );
    }
    final (:start, :end) = _period(request);
    final metrics = (_metrics(args) ?? _usual).intersection(
      request.phone.health.readable,
    );
    return card(
      'See your health data',
      operation: action,
      explanation: 'It sees totals and averages of what you share.',
      lines: [
        if (metrics.isNotEmpty) metrics.map(_inWords).join(', '),
        '${shownTime(start, zone)} to ${shownTime(end, zone)}',
      ],
      always: (scope: 'read', label: 'looking at your health data'),
    );
  }

  static String _inWords(HealthMetric metric) {
    final words = metric.wireName.replaceAll('_', ' ');
    return words[0].toUpperCase() + words.substring(1);
  }

  static String _plain(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';
}
