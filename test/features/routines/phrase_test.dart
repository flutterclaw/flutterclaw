import 'package:fc_runtime/fc_runtime.dart' show CronExpression;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/schedule/phrase.dart';

void main() {
  group('words for an expression', () {
    CronPhrase? phrase(String expression) =>
        CronPhrase.of(CronExpression.parse(expression));

    test('times of the day', () {
      final daily = phrase('30 7 * * *')!;
      expect((daily.rhythm as AtTimes).times, [(7, 30)]);
      expect(daily.days, isA<EveryDay>());
      expect((phrase('0 9,18 * * *')!.rhythm as AtTimes).times, hasLength(2));
      expect((phrase('0 17 * * 5')!.days as Weekdays).days, {5});
      expect((phrase('0 10 * * 0,6')!.days as Weekdays).days, {7, 6});
      expect((phrase('0 9 1 * *')!.days as MonthDays).days, [1]);
      final yearly = phrase('0 9 24 12 *')!.days as YearDay;
      expect((yearly.month, yearly.day), (12, 24));
      expect(phrase('0 9 * 3,4 *')!.months, [3, 4]);
    });

    test('rhythms', () {
      expect((phrase('* * * * *')!.rhythm as EveryMinutes).every, 1);
      expect((phrase('*/15 * * * *')!.rhythm as EveryMinutes).every, 15);
      final office = phrase('*/30 9-17 * * 1-5')!.rhythm as EveryMinutes;
      expect(office.window, (9, 17));
      final hourly = phrase('5 * * * *')!.rhythm as EveryHours;
      expect((hourly.every, hourly.minute), (1, 5));
      expect((phrase('0 */2 * * *')!.rhythm as EveryHours).every, 2);
      expect((phrase('0 8-18 * * *')!.rhythm as EveryHours).window, (8, 18));
    });

    test('a rhythm that begins later than midnight', () {
      final hours = phrase('0 9-18/2 * * *')!.rhythm as EveryHours;
      expect((hours.every, hours.window), (2, (9, 17)));
      // Four hours lie between the last one and the first.
      final uneven = phrase('0 */5 * * *')!.rhythm as EveryHours;
      expect((uneven.every, uneven.window), (5, (0, 20)));
      final minutes = phrase('*/20 9-17 * * *')!.rhythm as EveryMinutes;
      expect((minutes.every, minutes.last), (20, 40));
    });

    test('nothing for what no short sentence says well', () {
      for (final expression in [
        '*/7 * * * *',
        '1-7 9 * * *',
        '0 9 13 * 5',
        '0 1,3,5,8,13 * * *',
        '0 9 1-20 * *',
      ]) {
        expect(phrase(expression), isNull, reason: expression);
      }
    });
  });
}
