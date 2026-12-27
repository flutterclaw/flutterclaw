import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' show HealthInterval, HealthMetric;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

void main() {
  final zone = RuleZone.centralEurope();
  late FakePhone phone;

  setUp(() => phone = FakePhone());
  tearDown(() => phone.dispose());

  DateTime at(int month, int day, [int hour = 0, int minute = 0]) =>
      zone.instant(2027, month, day, hour, minute);

  Future<Map<String, Object?>> read(
    DateTime start,
    DateTime end,
    HealthMetric metric, {
    HealthInterval? interval,
  }) async {
    final data = await HealthSummary(
      phone.health,
      zone: zone,
    ).read(start: start, end: end, metrics: {metric}, interval: interval);
    return data.metrics[metric.wireName]! as Map<String, Object?>;
  }

  Future<List<String>> buckets(
    DateTime start,
    DateTime end,
    HealthInterval interval,
  ) async {
    final data = await HealthSummary(
      phone.health,
      zone: zone,
    ).read(start: start, end: end, metrics: const {}, interval: interval);
    return [
      for (final (:start, :end) in data.buckets)
        '${zone.text(start)} ${end.difference(start).inMinutes}',
    ];
  }

  test('days have 23 and 25 hours when the clocks change', () async {
    final spring = await buckets(at(3, 27), at(3, 30), HealthInterval.day);
    expect(spring.map((b) => b.split(' ').last), ['1440', '1380', '1440']);
    final autumn = await buckets(at(10, 31), at(11, 1), HealthInterval.day);
    expect(autumn.single.split(' ').last, '1500');
  });

  test('the hour that happens twice is there twice', () async {
    final hours = await buckets(
      at(10, 31, 1),
      at(10, 31, 4),
      HealthInterval.hour,
    );
    expect(hours.map((h) => h.substring(11, 25)), [
      '01:00:00+02:00',
      '02:00:00+02:00',
      '02:00:00+01:00',
      '03:00:00+01:00',
    ]);
  });

  test('weeks begin on Monday and months on the first', () async {
    final weeks = await buckets(at(1, 6), at(1, 19), HealthInterval.week);
    expect(weeks.map((w) => w.substring(0, 10)), [
      '2027-01-06',
      '2027-01-11',
      '2027-01-18',
    ]);
    final months = await buckets(at(1, 15), at(3, 2), HealthInterval.month);
    expect(months.map((m) => m.substring(0, 10)), [
      '2027-01-15',
      '2027-02-01',
      '2027-03-01',
    ]);
  });

  test('sums are per period and null where nothing was measured', () async {
    phone.health
      ..add(HealthMetric.steps, at(1, 4, 8), 1000)
      ..add(HealthMetric.steps, at(1, 4, 18), 500)
      ..add(HealthMetric.steps, at(1, 6, 0), 10);

    final steps = await read(at(1, 4), at(1, 7), HealthMetric.steps);

    expect(steps, {
      'unit': 'count',
      'total': 1510,
      'series': [1500, null, 10],
    });
  });

  test('nothing measured is null, never zero', () async {
    final steps = await read(at(1, 4), at(1, 6), HealthMetric.steps);
    expect(steps['total'], isNull);
    final heart = await read(at(1, 4), at(1, 6), HealthMetric.heartRate);
    expect(heart['average'], isNull);
    expect(heart['latest'], isNull);
    final sleep = await read(at(1, 4), at(1, 6), HealthMetric.sleep);
    expect(sleep['asleep'], isNull);
    expect(sleep['nights'], isEmpty);
  });

  test('measurements have average, extremes and the latest', () async {
    phone.health
      ..add(HealthMetric.heartRate, at(1, 4, 8), 60)
      ..add(HealthMetric.heartRate, at(1, 4, 9), 70)
      ..add(HealthMetric.heartRate, at(1, 5, 9), 110);

    final heart = await read(at(1, 4), at(1, 6), HealthMetric.heartRate);

    expect(heart['average'], 80);
    expect(heart['minimum'], 60);
    expect(heart['maximum'], 110);
    expect(heart['latest'], {
      'value': 110,
      'date': '2027-01-05T09:00:00+01:00',
    });
    expect(heart['series'], [65, 110]);
  });

  test('blood pressure has two sets of figures', () async {
    phone.health.add(
      HealthMetric.bloodPressure,
      at(1, 4, 8),
      120,
      secondValue: 80,
    );

    final pressure = await read(at(1, 4), at(1, 5), HealthMetric.bloodPressure);

    expect((pressure['systolic']! as Map)['average'], 120);
    expect((pressure['diastolic']! as Map)['average'], 80);
  });

  test('more samples than one answer holds are still all counted', () async {
    for (var i = 0; i < 4000; i++) {
      phone.health
        ..add(HealthMetric.heartRate, at(1, 4, 1, i % 60), 100)
        ..add(HealthMetric.heartRate, at(1, 5, 1, i % 60), 50);
    }

    final heart = await read(at(1, 4), at(1, 6), HealthMetric.heartRate);

    expect(heart['average'], 75);
    expect(heart['series'], [100, 50]);
  });

  test('more samples in one day than one answer holds are counted', () async {
    for (var i = 0; i < 9000; i++) {
      phone.health.add(
        HealthMetric.heartRate,
        at(1, 4, i < 6000 ? 2 : 20, i % 60),
        i < 6000 ? 60 : 120,
      );
    }

    final heart = await read(at(1, 4), at(1, 5), HealthMetric.heartRate);

    expect(heart['average'], 80);
    expect(heart['minimum'], 60);
  });

  void sleep(
    DateTime from,
    DateTime to,
    SleepKind kind, [
    String source = 'watch',
  ]) => phone.health.nights.add(
    SleepSpan(period: Period(from, to), kind: kind, source: source),
  );

  test('a night belongs to the day it ends on', () async {
    sleep(at(1, 4, 23), at(1, 5, 7), SleepKind.asleep);

    final monday = await read(at(1, 4), at(1, 5), HealthMetric.sleep);
    final tuesday = await read(at(1, 5), at(1, 6), HealthMetric.sleep);

    expect(monday['nights'], isEmpty);
    expect(tuesday['asleep'], 8);
    expect(
      (tuesday['nights']! as List).single,
      containsPair('date', '2027-01-05'),
    );
    expect(tuesday['series'], [8]);
  });

  test('two sources of one night are not added up', () async {
    sleep(at(1, 4, 23), at(1, 5, 7), SleepKind.inBed, 'phone');
    sleep(at(1, 4, 22), at(1, 5, 8), SleepKind.asleep, 'other app');
    sleep(at(1, 4, 23, 30), at(1, 5, 3), SleepKind.core);
    sleep(at(1, 5, 3), at(1, 5, 4), SleepKind.deep);
    sleep(at(1, 5, 4), at(1, 5, 4, 30), SleepKind.awake);
    sleep(at(1, 5, 4, 30), at(1, 5, 6), SleepKind.rem);
    // The same stretch twice from one source counts once.
    sleep(at(1, 5, 3), at(1, 5, 4), SleepKind.deep);

    final night = await read(at(1, 5), at(1, 6), HealthMetric.sleep);

    expect(night['asleep'], 6);
    expect(night['core'], 3.5);
    expect(night['deep'], 1);
    expect(night['rem'], 1.5);
    expect(night['awake'], 0.5);
    expect(night['in_bed'], 8);
  });

  test('a night across the spring change has its real length', () async {
    sleep(at(3, 27, 23), at(3, 28, 7), SleepKind.asleep);

    final night = await read(at(3, 28), at(3, 29), HealthMetric.sleep);

    expect(night['asleep'], 7);
  });

  test('a nap is part of the same day and the average is per day', () async {
    sleep(at(1, 4, 23), at(1, 5, 5), SleepKind.asleep);
    sleep(at(1, 5, 14), at(1, 5, 15), SleepKind.asleep);
    sleep(at(1, 6, 0), at(1, 6, 9), SleepKind.asleep);

    final two = await read(at(1, 5), at(1, 7), HealthMetric.sleep);

    expect(two['nights'], hasLength(2));
    expect(two['asleep'], 16);
    expect(two['average_asleep'], 8);
  });

  test('a night that ends after the range is not cut short', () async {
    sleep(at(1, 5, 23), at(1, 5, 23, 50), SleepKind.asleep);
    sleep(at(1, 5, 23, 50), at(1, 6, 7), SleepKind.asleep);

    final day = await read(at(1, 5), at(1, 6), HealthMetric.sleep);

    expect(day['nights'], isEmpty);
  });

  test('workouts come newest first with their minutes', () async {
    phone.health.trainings.add(
      Workout(
        period: Period(at(1, 4, 18), at(1, 4, 18, 45)),
        kind: 'outdoor run',
        distanceMeters: 8000,
      ),
    );

    final data = await HealthSummary(
      phone.health,
      zone: zone,
    ).read(start: at(1, 4), end: at(1, 5), metrics: {HealthMetric.workouts});

    expect(data.metrics['workouts'], [
      {
        'start': '2027-01-04T18:00:00+01:00',
        'activity_type': 'outdoor run',
        'duration_minutes': 45,
        'distance_m': 8000,
      },
    ]);
  });

  test('days as long as they can be read, and weeks after that', () async {
    Future<int> count(int day) async => (await HealthSummary(
      phone.health,
      zone: zone,
    ).read(start: at(1, 1), end: at(4, day), metrics: const {})).buckets.length;

    // 92 days, one of them an hour shorter.
    expect(await count(3), 92);
    expect(await count(4), 14);
  });

  test('ranges that make no sense are refused', () async {
    for (final (start, end, interval) in [
      (at(1, 5), at(1, 5), null),
      (at(1, 5), at(1, 4), null),
      (at(1, 1), zone.instant(2029, 2, 1), null),
      (at(1, 1), at(1, 6), HealthInterval.hour),
      (at(1, 1), at(4, 4), HealthInterval.day),
    ]) {
      await expectLater(
        HealthSummary(phone.health, zone: zone).read(
          start: start,
          end: end,
          metrics: {HealthMetric.steps},
          interval: interval,
        ),
        throwsA(isA<PhoneToolError>()),
      );
    }
    expect(phone.calls, isEmpty);
  });

  test('cancelling stops the reading', () async {
    final held = phone.hold('health.totals');
    final cancel = CancelToken();
    final reading = HealthSummary(phone.health, zone: zone).read(
      start: at(1, 4),
      end: at(1, 5),
      metrics: {HealthMetric.steps, HealthMetric.sleep},
      cancel: cancel,
    );
    final outcome = expectLater(reading, throwsA(isA<CancelledException>()));

    cancel.cancel();
    await outcome;
    held.complete();

    expect(phone.called, isNot(contains('health.sleep')));
  });
}
