import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcTime;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/schedule/by_hand.dart';
import 'package:flutterclaw/features/routines/schedule/draft.dart';

/// Wednesday, March 18, 2026, 9:41 UTC.
final now = DateTime.utc(2026, 3, 18, 9, 41);

void main() {
  group('the form', () {
    ScheduleDraft read(String expression) =>
        ScheduleDraft.of(RunByCron(expression), now)!;

    test('an expression with a simple form is read as that', () {
      final daily = read('30 7 * * *');
      expect(daily.kind, RepeatKind.daily);
      expect((daily.time.hour, daily.time.minute), (7, 30));
      expect(read('0 9 * * 0-6').kind, RepeatKind.daily);
      expect(read('@daily').kind, RepeatKind.daily);

      final days = read('30 7 * * 1-5');
      expect(days.kind, RepeatKind.days);
      expect(days.weekdays, {1, 2, 3, 4, 5});
      expect(read('0 10 * * sat,sun').weekdays, {6, 7});

      final monthly = read('0 9 15 * *');
      expect(monthly.kind, RepeatKind.monthly);
      expect(monthly.monthDays, {15});
    });

    test('everything else stays an expression', () {
      for (final expression in [
        '0 9 13 * 5',
        '0-30 9 * * *',
        '*/7 * * * *',
        '0 9 * 3 1-5',
        '0 1,3,5,8,13,14,22 * * *',
        '5,20 */2 * * *',
        'not cron',
      ]) {
        final draft = read(expression);
        expect(draft.kind, RepeatKind.cron, reason: expression);
        expect(draft.expression, expression);
      }
    });

    test('what it writes reads back the same', () {
      for (final expression in [
        '30 7 * * *',
        '0 17 * * 5',
        '5 0 * * 1-5',
        '0 10 * * 0,6',
        '0 9 * * 1,3,5',
        '45 23 31 * *',
        '0 9,18 * * *',
        '0,30 9 * * 1-5',
        '0 9 1,15 * *',
        '0 9 1 1,4,7,10 *',
        '0 9 24 12 *',
        '0 9 29 2 *',
        '*/15 * * * *',
        '*/15 9-17 * * 1-5',
        '0 */2 * * *',
        '5 * * * *',
        '0 9-17/2 * * *',
        '59 23 29 2 *',
      ]) {
        expect((read(expression).timing as RunByCron).expression, expression);
      }
    });

    test('an interval is read in the largest unit that fits', () {
      ScheduleDraft of(Duration interval) =>
          ScheduleDraft.of(RunEvery(interval), now)!;
      expect(
        (of(const Duration(days: 3)).count, of(const Duration(days: 3)).unit),
        (3, IntervalUnit.days),
      );
      expect(of(const Duration(hours: 36)).unit, IntervalUnit.hours);
      expect(of(const Duration(minutes: 90)).count, 90);
    });

    test('a rhythm by the clock keeps to it', () {
      // As RunEvery it would count from the moment of saving.
      final draft = read('*/30 * * * *');
      expect(draft.kind, RepeatKind.interval);
      final changed = draft.copyWith(count: 20).timing as RunByCron;
      expect(changed.expression, '*/20 * * * *');
      // 45 minutes do not fit into an hour.
      expect(draft.copyWith(count: 45).timing, isA<RunEvery>());
      expect(draft.copyWith(count: 45).problem(now), isNull);
    });

    test('keeps the zone of a routine', () {
      final draft = ScheduleDraft.of(
        const RunByCron('0 3 * * *', timeZone: 'Europe/Berlin'),
        now,
      )!;
      final written = draft.copyWith(times: const [FcTime(4, 0)]).timing;
      expect((written as RunByCron).expression, '0 4 * * *');
      expect(written.timeZone, 'Europe/Berlin');
    });

    test('one time is read in the clock of the phone', () {
      final at = DateTime(2026, 4, 2, 18, 30);
      final draft = ScheduleDraft.of(RunOnce(at.toUtc()), now)!;
      expect(draft.kind, RepeatKind.once);
      expect(draft.date, DateTime(2026, 4, 2));
      expect((draft.timing as RunOnce).at, at);
    });

    test('a schedule this app does not know has no form', () {
      expect(ScheduleDraft.of(const RunOtherwise('sunrise'), now), isNull);
    });

    test('says what keeps it from being saved', () {
      final draft = ScheduleDraft.initial(now);
      expect(draft.problem(now), isNull);
      expect(
        draft
            .copyWith(kind: RepeatKind.once, date: DateTime(2026, 3, 1))
            .problem(now),
        ScheduleProblem.past,
      );
      expect(
        draft.copyWith(kind: RepeatKind.days, weekdays: {}).problem(now),
        ScheduleProblem.noDays,
      );
      expect(
        draft.copyWith(kind: RepeatKind.monthly, monthDays: {}).problem(now),
        ScheduleProblem.noDays,
      );
      expect(
        draft.copyWith(kind: RepeatKind.monthly, months: {}).problem(now),
        ScheduleProblem.noMonths,
      );
      expect(
        draft
            .copyWith(kind: RepeatKind.monthly, monthDays: {31}, months: {2, 4})
            .problem(now),
        ScheduleProblem.never,
      );
      expect(
        draft
            .copyWith(times: const [FcTime(7, 30), FcTime(19, 0)])
            .problem(now),
        ScheduleProblem.times,
      );
      final office = draft.copyWith(
        kind: RepeatKind.interval,
        window: () => const HourWindow(9, 18),
      );
      expect(office.problem(now), isNull);
      expect(office.copyWith(count: 45).problem(now), ScheduleProblem.uneven);
      expect(
        office.copyWith(window: () => const HourWindow(18, 9)).problem(now),
        ScheduleProblem.hours,
      );
      expect(
        office.copyWith(intervalDays: {}).problem(now),
        ScheduleProblem.noDays,
      );
      expect(
        draft.copyWith(kind: RepeatKind.interval, count: 0).problem(now),
        ScheduleProblem.interval,
      );
      expect(
        draft
            .copyWith(
              kind: RepeatKind.interval,
              count: 400,
              unit: IntervalUnit.days,
            )
            .problem(now),
        ScheduleProblem.interval,
      );
      expect(
        draft.copyWith(kind: RepeatKind.cron, expression: '0 9').problem(now),
        ScheduleProblem.cron,
      );
      expect(
        draft
            .copyWith(kind: RepeatKind.cron, expression: '0 0 30 2 *')
            .problem(now),
        ScheduleProblem.never,
      );
    });
  });

  group('a wish of somebody who never heard of cron', () {
    final start = ScheduleDraft.initial(now);
    final interval = start.copyWith(kind: RepeatKind.interval);
    final wishes = <String, (ScheduleDraft, String)>{
      'every weekday at 7': (
        start.copyWith(kind: RepeatKind.days, times: const [FcTime(7, 0)]),
        '0 7 * * 1-5',
      ),
      'every two hours between 9 and 18': (
        interval.copyWith(
          count: 2,
          unit: IntervalUnit.hours,
          window: () => const HourWindow(9, 18),
        ),
        '0 9-18/2 * * *',
      ),
      'the first of the month': (
        start.copyWith(kind: RepeatKind.monthly),
        '0 9 1 * *',
      ),
      'every day at 9 and at 21': (
        start.copyWith(times: const [FcTime(21, 0), FcTime(9, 0)]),
        '0 9,21 * * *',
      ),
      'on weekends at 10': (
        start.copyWith(
          kind: RepeatKind.days,
          weekdays: {6, 7},
          times: const [FcTime(10, 0)],
        ),
        '0 10 * * 0,6',
      ),
      'Mondays and Thursdays at 18:30': (
        start.copyWith(
          kind: RepeatKind.days,
          weekdays: {4, 1},
          times: const [FcTime(18, 30)],
        ),
        '30 18 * * 1,4',
      ),
      'every half hour at work': (
        interval.copyWith(
          window: () => const HourWindow(8, 17),
          intervalDays: ScheduleDraft.workdays,
        ),
        '*/30 8-16 * * 1-5',
      ),
      'every hour on Saturdays': (
        interval.copyWith(
          count: 1,
          unit: IntervalUnit.hours,
          intervalDays: {6},
        ),
        '0 * * * 6',
      ),
      'on the 1st and the 15th': (
        start.copyWith(kind: RepeatKind.monthly, monthDays: {15, 1}),
        '0 9 1,15 * *',
      ),
      'at the beginning of each quarter': (
        start.copyWith(kind: RepeatKind.monthly, months: {1, 4, 7, 10}),
        '0 9 1 1,4,7,10 *',
      ),
      'every birthday, on the 24th of December': (
        start.copyWith(kind: RepeatKind.yearly, date: DateTime(2026, 12, 24)),
        '0 9 24 12 *',
      ),
      'at midnight': (start.copyWith(times: const [FcTime(0, 0)]), '0 0 * * *'),
      'every hour until midnight, from 20:00 on': (
        interval.copyWith(
          count: 1,
          unit: IntervalUnit.hours,
          window: () => const HourWindow(20, 24),
        ),
        '0 20-23 * * *',
      ),
      'every five minutes between 6 and 7': (
        interval.copyWith(count: 5, window: () => const HourWindow(6, 7)),
        '*/5 6 * * *',
      ),
      'three times a day': (
        start.copyWith(
          times: const [FcTime(8, 0), FcTime(13, 0), FcTime(20, 0)],
        ),
        '0 8,13,20 * * *',
      ),
    };
    for (final MapEntry(key: wish, value: (draft, expression))
        in wishes.entries) {
      test(wish, () {
        expect(draft.problem(now), isNull);
        expect((draft.timing as RunByCron).expression, expression);
        // It comes back in the same simple form.
        final again = ScheduleDraft.of(draft.timing, now)!;
        expect(again.kind, draft.kind);
      });
    }

    test('once, tomorrow at 15:00', () {
      final draft = start.copyWith(
        kind: RepeatKind.once,
        times: const [FcTime(15, 0)],
      );
      expect(draft.problem(now), isNull);
      expect((draft.timing as RunOnce).at, DateTime(2026, 3, 19, 15));
    });

    test('every 45 minutes, every three days, every two weeks', () {
      Duration every(int count, IntervalUnit unit) =>
          (interval.copyWith(count: count, unit: unit).timing as RunEvery)
              .interval;
      expect(every(45, IntervalUnit.minutes), const Duration(minutes: 45));
      expect(every(3, IntervalUnit.days), const Duration(days: 3));
      expect(every(2, IntervalUnit.weeks), const Duration(days: 14));
    });

    test('when I tell it to', () {
      final draft = start.copyWith(kind: RepeatKind.byHand);
      expect(draft.problem(now), isNull);
      expect(isByHand(draft.timing), isTrue);
      expect(ScheduleDraft.of(draft.timing, now)!.kind, RepeatKind.byHand);
    });
  });
}
