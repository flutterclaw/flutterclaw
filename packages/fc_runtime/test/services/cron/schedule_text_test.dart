import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/cron/schedule_text.dart';
import 'package:fc_runtime/src/services/cron/schedule_times.dart';
import 'package:test/test.dart';

final DateTime _now = DateTime.utc(2027, 1, 4, 9);

String _read(String text, {String? timeZone}) {
  final schedule = parseScheduleText(
    text,
    now: _now,
    timeZone: timeZone,
    phoneZone: 'Europe/Madrid',
  );
  return switch (schedule) {
    RunOnce(:final at) => 'once ${at.toIso8601String()}',
    RunEvery(:final interval) => 'every ${interval.inMinutes}m',
    RunOnCron(:final expression, :final timeZone) =>
      '$expression${timeZone == null ? '' : ' $timeZone'}',
    RunByHand() || RunWhen() => 'manual',
  };
}

void main() {
  for (final (text, expected) in const [
    ('30m', 'every 30m'),
    ('every 2h', 'every 120m'),
    ('Every 90 minutes', 'every 90m'),
    ('every 1h30m', 'every 90m'),
    ('every hour', 'every 60m'),
    ('every day', 'every 1440m'),
    ('2w', 'every 20160m'),
    ('in 30m', 'once 2027-01-04T09:30:00.000Z'),
    ('every monday 9am', '0 9 * * 1'),
    ('mondays at 9:30 pm', '30 21 * * 1'),
    ('every tue, thu and sat at 18:30', '30 18 * * 2,4,6'),
    ('weekdays at 9am', '0 9 * * 1-5'),
    ('weekends at noon', '0 12 * * 0,6'),
    ('every day at 12am', '0 0 * * *'),
    ('daily at midnight', '0 0 * * *'),
    ('0 9 * * 1-5', '0 9 * * 1-5'),
    ('@daily', '@daily'),
    // Without an offset it is a time on the phone, which is an hour ahead.
    ('2027-03-09T14:00', 'once 2027-03-09T13:00:00.000Z'),
    ('2027-03-09T14:00:00Z', 'once 2027-03-09T14:00:00.000Z'),
    ('2027-07-09 14:00', 'once 2027-07-09T12:00:00.000Z'),
  ]) {
    test('reads "$text"', () => expect(_read(text), expected));
  }

  test('"manual" is no time at all', () {
    final schedule = parseScheduleText(' Manual ', now: _now);
    expect(schedule, isA<RunByHand>());
    const times = ScheduleTimes(phoneZone: null);
    expect(times.upcoming(schedule, now: _now, count: 3), isEmpty);
    expect(CronSchedule.tryParse(schedule.toJson()), isA<RunByHand>());
    expect(describeSchedule(schedule, const Phrases()), isNotEmpty);
  });

  test('a zone of its own applies to clock times', () {
    expect(
      _read('every day at 7am', timeZone: 'America/New_York'),
      '0 7 * * * America/New_York',
    );
    expect(
      _read('2027-01-09T14:00', timeZone: 'America/New_York'),
      'once 2027-01-09T19:00:00.000Z',
    );
  });

  for (final text in const [
    '',
    'soon',
    'every monday',
    'every 9',
    'every monday 25:00',
    'every monday 13pm',
    '0m',
    'tomorrow at 9',
    '2027-13-45',
    '2027-03-09T25:00',
    '2027-03-09 14:75',
  ]) {
    test('refuses "$text"', () {
      expect(() {
        final schedule = parseScheduleText(text, now: _now);
        const ScheduleTimes(phoneZone: null).check(schedule, now: _now);
      }, throwsA(isA<RuntimeRefusal>()));
    });
  }

  group('intervals', () {
    const times = ScheduleTimes(phoneZone: null);

    test('keep their beat however late a run starts', () {
      const schedule = RunEvery(Duration(minutes: 30));
      DateTime? next(DateTime after) =>
          times.next(schedule, after: after, anchor: _now);
      expect(next(_now), DateTime.utc(2027, 1, 4, 9, 30));
      expect(
        next(DateTime.utc(2027, 1, 4, 9, 37, 12)),
        DateTime.utc(2027, 1, 4, 10),
      );
      expect(
        next(DateTime.utc(2027, 1, 7, 9, 1)),
        DateTime.utc(2027, 1, 7, 9, 30),
      );
    });

    test('keep it when the clock is set back before the start', () {
      expect(
        times.next(
          const RunEvery(Duration(hours: 1)),
          after: _now.subtract(const Duration(days: 2, minutes: 10)),
          anchor: _now,
        ),
        _now.subtract(const Duration(days: 2)),
      );
    });
  });
}
