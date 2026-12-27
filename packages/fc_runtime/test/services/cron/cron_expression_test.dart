import 'package:fc_runtime/src/kernel/zones.dart';
import 'package:fc_runtime/src/services/cron/cron_expression.dart';
import 'package:test/test.dart';

/// The next [count] times after [from], both as wall-clock times in [zone]
/// with their offset.
List<String> _next(
  String expression, {
  required String from,
  String zone = 'UTC',
  int count = 3,
}) {
  final location = findZone(zone)!;
  final parsed = CronExpression.parse(expression);
  final times = <String>[];
  DateTime? at = DateTime.parse(from).toUtc();
  while (times.length < count) {
    at = parsed.nextAfter(at!, location);
    if (at == null) break;
    final local = wallClock(at, location);
    final offset = local.difference(at).inMinutes;
    final hours = (offset.abs() ~/ 60).toString().padLeft(2, '0');
    times.add(
      '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][local.weekday - 1]} '
      '${local.toIso8601String().substring(0, 16)}'
      '${offset < 0 ? '-' : '+'}$hours',
    );
  }
  return times;
}

void main() {
  group('table', () {
    // 2027-01-04 is a Monday.
    const from = '2027-01-04T09:00:00Z';
    for (final (expression, expected) in const [
      (
        '0 9 * * 1',
        [
          'Mon 2027-01-11T09:00+00',
          'Mon 2027-01-18T09:00+00',
          'Mon 2027-01-25T09:00+00',
        ],
      ),
      (
        '0 9 * * 1-5',
        [
          'Tue 2027-01-05T09:00+00',
          'Wed 2027-01-06T09:00+00',
          'Thu 2027-01-07T09:00+00',
          'Fri 2027-01-08T09:00+00',
          'Mon 2027-01-11T09:00+00',
        ],
      ),
      (
        '0 9 1 * *',
        [
          'Mon 2027-02-01T09:00+00',
          'Mon 2027-03-01T09:00+00',
          'Thu 2027-04-01T09:00+00',
        ],
      ),
      // The 13th or a Friday.
      (
        '0 9 13 * 5',
        [
          'Fri 2027-01-08T09:00+00',
          'Wed 2027-01-13T09:00+00',
          'Fri 2027-01-15T09:00+00',
        ],
      ),
      (
        '*/15 8-18 * * 1,3-5',
        [
          'Mon 2027-01-04T09:15+00',
          'Mon 2027-01-04T09:30+00',
          'Mon 2027-01-04T09:45+00',
          'Mon 2027-01-04T10:00+00',
        ],
      ),
      (
        '45 18 * * 1,3-5',
        [
          'Mon 2027-01-04T18:45+00',
          'Wed 2027-01-06T18:45+00',
          'Thu 2027-01-07T18:45+00',
          'Fri 2027-01-08T18:45+00',
          'Mon 2027-01-11T18:45+00',
        ],
      ),
      (
        '30 7 * feb,JUL mon',
        ['Mon 2027-02-01T07:30+00', 'Mon 2027-02-08T07:30+00'],
      ),
      ('0 0 * january sunday', ['Sun 2027-01-10T00:00+00']),
      (
        '0 9 * * mon-wed',
        ['Tue 2027-01-05T09:00+00', 'Wed 2027-01-06T09:00+00'],
      ),
      ('0 9 * * 7', ['Sun 2027-01-10T09:00+00', 'Sun 2027-01-17T09:00+00']),
      (
        '0 9 * * sat-sun',
        ['Sat 2027-01-09T09:00+00', 'Sun 2027-01-10T09:00+00'],
      ),
      ('0 9 * * 6-7', ['Sat 2027-01-09T09:00+00', 'Sun 2027-01-10T09:00+00']),
      ('5/20 9 * * *', ['Mon 2027-01-04T09:05+00', 'Mon 2027-01-04T09:25+00']),
      ('0 9 29 2 *', ['Tue 2028-02-29T09:00+00', 'Sun 2032-02-29T09:00+00']),
      ('0 0 31 * *', ['Sun 2027-01-31T00:00+00', 'Wed 2027-03-31T00:00+00']),
      ('@hourly', ['Mon 2027-01-04T10:00+00', 'Mon 2027-01-04T11:00+00']),
      ('@daily', ['Tue 2027-01-05T00:00+00', 'Wed 2027-01-06T00:00+00']),
      ('@midnight', ['Tue 2027-01-05T00:00+00']),
      ('@weekly', ['Sun 2027-01-10T00:00+00', 'Sun 2027-01-17T00:00+00']),
      ('@monthly', ['Mon 2027-02-01T00:00+00', 'Mon 2027-03-01T00:00+00']),
      ('@yearly', ['Sat 2028-01-01T00:00+00']),
      ('@annually', ['Sat 2028-01-01T00:00+00']),
      // A step from a star restricts the day, but still means "and".
      ('0 9 */2 * 1', ['Mon 2027-01-11T09:00+00', 'Mon 2027-01-25T09:00+00']),
      ('0 9 ? * 1', ['Mon 2027-01-11T09:00+00']),
    ]) {
      test(expression, () {
        expect(_next(expression, from: from, count: expected.length), expected);
      });
    }

    test('never repeats the time it starts from', () {
      expect(_next('0 9 * * *', from: from, count: 1), [
        'Tue 2027-01-05T09:00+00',
      ]);
      expect(_next('0 9 * * *', from: '2027-01-04T08:59:59.999Z', count: 1), [
        'Mon 2027-01-04T09:00+00',
      ]);
    });

    test('knows days that never come', () {
      expect(_next('0 0 30 2 *', from: from), isEmpty);
      expect(_next('0 0 31 4,6,9,11 *', from: from), isEmpty);
    });

    test('finds a leap day over the year 2100', () {
      expect(_next('0 0 29 2 *', from: '2096-03-01T00:00:00Z', count: 1), [
        'Fri 2104-02-29T00:00+00',
      ]);
    });
  });

  group('clocks go forward', () {
    for (final (zone, day, before, offsets) in const [
      ('Europe/Madrid', '2027-03-28', '2027-03-27T12:00:00Z', ('+01', '+02')),
      (
        'America/New_York',
        '2027-03-14',
        '2027-03-13T12:00:00Z',
        ('-05', '-04'),
      ),
    ]) {
      final (_, after) = offsets;
      test('$zone: a time in the gap runs when the gap is over', () {
        // In Madrid 02:00 becomes 03:00, in New York as well.
        expect(_next('30 2 * * *', from: before, zone: zone, count: 2), [
          'Sun ${day}T03:00$after',
          'Mon ${_dayAfter(day)}T02:30$after',
        ]);
      });
      test('$zone: a time after the gap keeps its place on the clock', () {
        expect(_next('0 9 * * *', from: before, zone: zone, count: 2), [
          if (zone == 'Europe/Madrid')
            'Sun ${day}T09:00$after'
          else
            'Sat 2027-03-13T09:00-05',
          if (zone == 'Europe/Madrid')
            'Mon ${_dayAfter(day)}T09:00$after'
          else
            'Sun ${day}T09:00$after',
        ]);
      });
      test('$zone: several times in the gap are one run', () {
        final times = _next('0,30 2 * * *', from: before, zone: zone);
        expect(times, [
          'Sun ${day}T03:00$after',
          'Mon ${_dayAfter(day)}T02:00$after',
          'Mon ${_dayAfter(day)}T02:30$after',
        ]);
      });
    }

    test('hourly jobs skip the missing hour', () {
      expect(
        _next(
          '30 * * * *',
          from: '2027-03-28T00:00:00Z',
          zone: 'Europe/Madrid',
        ),
        [
          'Sun 2027-03-28T01:30+01',
          'Sun 2027-03-28T03:30+02',
          'Sun 2027-03-28T04:30+02',
        ],
      );
    });
  });

  group('clocks go back', () {
    for (final (zone, day, before, early, late, hour) in const [
      (
        'Europe/Madrid',
        '2027-10-31',
        '2027-10-30T20:00:00Z',
        '+02',
        '+01',
        '02',
      ),
      (
        'America/New_York',
        '2027-11-07',
        '2027-11-06T20:00:00Z',
        '-04',
        '-05',
        '01',
      ),
    ]) {
      test('$zone: a fixed time runs once, the first time', () {
        expect(
          _next(
            '30 ${int.parse(hour)} * * *',
            from: before,
            zone: zone,
            count: 2,
          ),
          ['Sun ${day}T$hour:30$early', 'Mon ${_dayAfter(day)}T$hour:30$late'],
        );
      });
      test('$zone: an hourly job runs in both hours', () {
        final start = DateTime.parse(before).add(const Duration(hours: 2));
        final times = _next(
          '30 * * * *',
          from: start.toIso8601String(),
          zone: zone,
          count: 12,
        );
        expect(times.where((time) => time.contains('T$hour:30')), [
          'Sun ${day}T$hour:30$early',
          'Sun ${day}T$hour:30$late',
        ]);
      });
    }
  });

  test('a zone without daylight saving time never moves', () {
    const zone = 'America/Argentina/Buenos_Aires';
    final times = _next(
      '0 9 1 * *',
      from: '2027-01-02T00:00:00Z',
      zone: zone,
      count: 12,
    );
    expect(times, hasLength(12));
    expect(times.every((time) => time.endsWith('T09:00-03')), isTrue);
  });

  group('refuses', () {
    for (final expression in const [
      '',
      '* * * *',
      '0 0 9 * * 1',
      '60 9 * * *',
      '0 24 * * *',
      '0 9 0 * *',
      '0 9 32 * *',
      '0 9 * 13 *',
      '0 9 * * 8',
      '0 9 * * mo',
      '0 9 * foo *',
      '0 9 L * *',
      '0 9 15W * *',
      '0 9 * * 5#2',
      '*/0 * * * *',
      '*/-5 * * * *',
      '10-5 * * * *',
      '1,,2 * * * *',
      '1-2-3 * * * *',
      '1/2/3 * * * *',
      '-1 * * * *',
      '@reboot',
      '@every 5m',
    ]) {
      test('"$expression"', () {
        expect(() => CronExpression.parse(expression), throwsFormatException);
      });
    }
  });

  test('says which field is wrong', () {
    CronFormatException errorOf(String text) {
      try {
        CronExpression.parse(text);
      } on CronFormatException catch (error) {
        return error;
      }
      throw TestFailure('"$text" was accepted');
    }

    expect(errorOf('0 25 * * *').field, CronField.hour);
    expect(errorOf('0 25 * * *').source, '25');
    expect(errorOf('0 9 * * mon-xyz').field, CronField.weekday);
    expect(errorOf('0 9 * *').field, isNull);
    expect(CronExpression.tryParse('0 9 * *'), isNull);
  });

  test('tells its values', () {
    final weekdays = CronExpression.parse('*/30 9,17 * JAN mon-fri');
    expect(weekdays.fields, ['*/30', '9,17', '*', 'jan', 'mon-fri']);
    expect(weekdays.minutes, [0, 30]);
    expect(weekdays.hours, [9, 17]);
    expect(weekdays.months, [1]);
    expect(weekdays.weekdays, {1, 2, 3, 4, 5});
    expect(weekdays.followsClock, isFalse);
    expect(weekdays.runsOn(DateTime(2027, 1, 4)), isTrue);
    expect(weekdays.runsOn(DateTime(2027, 1, 3)), isFalse);
    expect(weekdays.runsOn(DateTime(2027, 2)), isFalse);
    expect(CronExpression.parse('@hourly').followsClock, isTrue);
    expect(CronExpression.parse('@daily').fields, ['0', '0', '*', '*', '*']);
  });
}

String _dayAfter(String day) =>
    DateTime.parse('${day}T12:00:00Z')
        .add(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
