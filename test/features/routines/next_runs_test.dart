import 'package:fc_client/fc_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/schedule/next_runs.dart';
import 'package:flutterclaw/features/routines/schedule/zones.dart';
import 'package:flutterclaw/features/routines/upcoming.dart';

final berlin = RoutineZone.named('Europe/Berlin')!;

final newYork = RoutineZone.named('America/New_York')!;

final utc = RoutineZone.named('UTC')!;

List<DateTime> times(
  String expression,
  DateTime from,
  RoutineZone zone, {
  int count = 3,
}) => [
  for (final run in nextRuns(RunByCron(expression), from, zone, count: count))
    run.at,
];

/// Wednesday, March 18, 2026, 9:41 UTC.
final now = DateTime.utc(2026, 3, 18, 9, 41);

void main() {
  test('OpenClaw counts a changed interval from the last run', () {
    DateTime next(Duration interval, {DateTime? lastRunAt}) =>
        runsOfNewInterval(
          Routine(
            machineId: 'm1',
            agentId: 'main',
            id: 'j1',
            name: 'Water',
            timing: const RunEvery(Duration(days: 1)),
            countsFrom: DateTime.utc(2026, 3, 1, 8),
            lastRunAt: lastRunAt,
          ),
          RunEvery(interval),
          MachineKind.openClaw,
          now,
        ).first.at;

    final last = DateTime.utc(2026, 3, 18, 7, 30);
    expect(
      next(const Duration(hours: 4), lastRunAt: last),
      DateTime.utc(2026, 3, 18, 11, 30),
    );
    // That would be over, so it is the beat of the job.
    expect(
      next(const Duration(hours: 1), lastRunAt: last),
      DateTime.utc(2026, 3, 18, 10),
    );
    expect(next(const Duration(hours: 1)), DateTime.utc(2026, 3, 18, 10));
  });

  group('next runs', () {
    test('are the three after now', () {
      expect(times('30 7 * * 1-5', now, utc), [
        DateTime.utc(2026, 3, 19, 7, 30),
        DateTime.utc(2026, 3, 20, 7, 30),
        DateTime.utc(2026, 3, 23, 7, 30),
      ]);
      expect(
        times('41 9 * * *', now, utc).first,
        DateTime.utc(2026, 3, 19, 9, 41),
      );
      expect(
        times('42 9 * * *', now, utc).first,
        DateTime.utc(2026, 3, 18, 9, 42),
      );
    });

    test('skip months that lack the day', () {
      expect(times('0 0 31 * *', now, utc), [
        DateTime.utc(2026, 3, 31),
        DateTime.utc(2026, 5, 31),
        DateTime.utc(2026, 7, 31),
      ]);
      expect(times('0 0 29 2 *', now, utc, count: 1), [
        DateTime.utc(2028, 2, 29),
      ]);
      expect(times('0 0 30 2 *', now, utc), isEmpty);
    });

    test('follow the clock of their zone', () {
      // Berlin is one hour ahead in winter and two in summer.
      expect(times('0 3 * * *', DateTime.utc(2026, 3, 27), berlin), [
        DateTime.utc(2026, 3, 27, 2),
        DateTime.utc(2026, 3, 28, 2),
        DateTime.utc(2026, 3, 29, 1),
      ]);
    });

    test('a time that the clocks skip runs when they have moved', () {
      final runs = nextRuns(
        const RunByCron('30 2 * * *'),
        DateTime.utc(2026, 3, 28, 12),
        berlin,
      );
      // On the 29th there is no 2:30 in Berlin: 3:00 summer time is 1:00 UTC.
      expect(runs.first.at, DateTime.utc(2026, 3, 29, 1));
      expect(runs.first.note, ClockNote.skippedHour);
      expect(runs.first.written?.hour, 2);
      expect(runs.first.written?.minute, 30);
      expect(runs[1].at, DateTime.utc(2026, 3, 30, 0, 30));
      expect(runs[1].note, isNull);
    });

    test('two skipped times that move to the same moment run once', () {
      expect(times('0,30 2 * * *', DateTime.utc(2026, 3, 28, 12), berlin), [
        DateTime.utc(2026, 3, 29, 1),
        DateTime.utc(2026, 3, 30),
        DateTime.utc(2026, 3, 30, 0, 30),
      ]);
    });

    test('a time that comes twice runs the first time', () {
      final runs = nextRuns(
        const RunByCron('30 2 * * *'),
        DateTime.utc(2026, 10, 24, 12),
        berlin,
      );
      // 2:30 summer time is 0:30 UTC, the winter one 1:30 UTC.
      expect(runs.first.at, DateTime.utc(2026, 10, 25, 0, 30));
      expect(runs.first.note, ClockNote.repeatedHour);
      expect(runs[1].at, DateTime.utc(2026, 10, 26, 1, 30));
      // Asked between the two, the next one is a day later.
      expect(
        times('30 2 * * *', DateTime.utc(2026, 10, 25, 1), berlin, count: 1),
        [DateTime.utc(2026, 10, 26, 1, 30)],
      );
    });

    test('what runs every hour follows the clock as it is', () {
      expect(times('0 * * * *', DateTime.utc(2026, 3, 29, 0, 30), berlin), [
        DateTime.utc(2026, 3, 29, 1),
        DateTime.utc(2026, 3, 29, 2),
        DateTime.utc(2026, 3, 29, 3),
      ]);
      expect(times('15 * * * *', DateTime.utc(2026, 10, 25), berlin), [
        DateTime.utc(2026, 10, 25, 0, 15),
        DateTime.utc(2026, 10, 25, 1, 15),
        DateTime.utc(2026, 10, 25, 2, 15),
      ]);
    });

    test('works on the other side of the world', () {
      // New York moves to summer time on March 8, at 7:00 UTC.
      final runs = nextRuns(
        const RunByCron('30 2 * * *'),
        DateTime.utc(2026, 3, 7, 12),
        newYork,
      );
      expect(runs.first.at, DateTime.utc(2026, 3, 8, 7));
      expect(runs.first.note, ClockNote.skippedHour);
    });

    test('once is only ahead', () {
      final at = now.add(const Duration(hours: 1));
      expect(nextRuns(RunOnce(at), now, utc).single.at, at);
      expect(nextRuns(RunOnce(now), now, utc), isEmpty);
    });

    test('intervals keep the beat of a known run', () {
      final anchor = DateTime.utc(2026, 3, 18, 9);
      final runs = nextRuns(
        const RunEvery(Duration(minutes: 30)),
        now,
        utc,
        anchor: anchor,
      );
      expect(
        [for (final run in runs) run.at],
        [
          DateTime.utc(2026, 3, 18, 10),
          DateTime.utc(2026, 3, 18, 10, 30),
          DateTime.utc(2026, 3, 18, 11),
        ],
      );
      expect(
        nextRuns(const RunEvery(Duration.zero), now, utc, anchor: anchor),
        isEmpty,
      );
    });

    test('nothing for what cannot be computed', () {
      expect(nextRuns(const RunOtherwise('sunrise'), now, utc), isEmpty);
      expect(times('nonsense', now, utc), isEmpty);
    });
  });

  group('next runs of a routine', () {
    Routine routine(RoutineTiming timing, {DateTime? next}) => Routine(
      machineId: 'studio',
      agentId: 'default',
      id: 'r',
      name: 'r',
      timing: timing,
      nextRunAt: next,
    );

    test('follow the clock of the machine when it says the same', () {
      // The next 7:30 of this computer, in whatever time zone it is.
      final here = now.toLocal();
      var next = DateTime(here.year, here.month, here.day, 7, 30);
      if (!next.isAfter(here)) {
        next = DateTime(here.year, here.month, here.day + 1, 7, 30);
      }
      final upcoming = Upcoming.of(
        routine(const RunByCron('30 7 * * *'), next: next),
        now,
        null,
      );
      expect(upcoming.runs, hasLength(3));
      expect(upcoming.isByMachineClock, isFalse);
    });

    test('stop at the first one when the machine has another clock', () {
      final next = DateTime(2026, 3, 19, 13, 30);
      final upcoming = Upcoming.of(
        routine(const RunByCron('30 7 * * *'), next: next),
        now,
        null,
      );
      expect(upcoming.runs.single.at, next.toUtc());
      expect(upcoming.isByMachineClock, isTrue);
    });

    test('of this phone are computed here', () {
      final upcoming = Upcoming.of(
        routine(const RunByCron('30 7 * * *')),
        now,
        RoutineZone.phone,
      );
      expect(upcoming.runs, hasLength(3));
    });

    test('of a machine whose clock is known are said in that of the phone', () {
      final upcoming = Upcoming.of(
        routine(const RunByCron('30 7 * * *')),
        now,
        const RoutineZone.fixed(Duration(hours: 3)),
      );
      expect(upcoming.isByMachineClock, isFalse);
      expect(upcoming.runs, hasLength(3));
      expect(
        (upcoming.runs.first.at.hour, upcoming.runs.first.at.minute),
        (4, 30),
      );
    });

    test('an interval without a known run shows none', () {
      final upcoming = Upcoming.of(
        routine(const RunEvery(Duration(days: 1))),
        now,
        null,
      );
      expect(upcoming.runs, isEmpty);
    });

    test('a zone this phone does not know is left to the machine', () {
      final upcoming = Upcoming.of(
        routine(const RunByCron('0 9 * * *', timeZone: 'Mars/Olympus')),
        now,
        null,
      );
      expect(upcoming.isByMachineClock, isTrue);
    });
  });
}
