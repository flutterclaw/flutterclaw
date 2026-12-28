import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/facts.dart';
import 'package:flutterclaw/features/routines/schedule_words.dart';
import 'package:flutterclaw/words/generated/words.dart';
import 'package:flutterclaw/words/when.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(initializeDateFormatting);

  final words = lookupWords(const Locale('en'));
  final now = DateTime(2026, 3, 18, 9, 41);
  final when = When(words, now, is24Hours: true);

  test('a cron expression is one sentence', () {
    const said = {
      '30 7 * * 1-5': 'Weekdays at 07:30',
      '0 9 * * *': 'Every day at 09:00',
      '0 9,18 * * *': 'Every day at 09:00 and 18:00',
      '0 10 * * 0,6': 'Weekends at 10:00',
      '0 17 * * 5': 'Every Friday at 17:00',
      '0 8 * * 1,3,5': 'Mon, Wed and Fri at 08:00',
      '0 8 1 * *': 'Monthly on day 1 at 08:00',
      '0 8 1,15 * *': 'Monthly on days 1 and 15 at 08:00',
      '0 8 29 2 *': 'Every year on February 29 at 08:00',
      '*/15 * * * *': 'Every 15 minutes',
      '*/15 9-17 * * 1-5': 'Every 15 minutes from 09:00 to 17:45, on weekdays',
      '0 */2 * * *': 'Every 2 hours',
      '0 9-18/2 * * *': 'Every 2 hours from 09:00 to 17:00',
      '0,30 9 * * *': 'Every day at 09:00 and 09:30',
      '59 23 29 2 *': 'Every year on February 29 at 23:59',
    };
    for (final MapEntry(key: expression, value: sentence) in said.entries) {
      expect(
        words.cronSchedule(expression, when),
        sentence,
        reason: expression,
      );
    }
  });

  test('what has no sentence says it is one of its own kind', () {
    for (final expression in ['1-7 3 1-9 1,3 1', 'nonsense', '']) {
      expect(
        words.cronSchedule(expression, when),
        'Custom schedule',
        reason: expression,
      );
    }
  });

  test('days of the month are written as in each language', () {
    String said(String language, String days) {
      final words = lookupWords(Locale(language));
      final when = When(words, now, is24Hours: true);
      return words.cronSchedule('0 8 $days * *', when);
    }

    expect(said('fr', '1'), 'Chaque mois le 1er à 08:00');
    expect(said('fr', '1,21'), 'Chaque mois les 1er et 21 à 08:00');
    expect(said('de', '1,15'), 'Monatlich am 1. und 15. um 08:00');
    expect(said('ja', '1,15'), contains('1日'));
  });

  test('every 21 minutes is not every minute', () {
    final words = lookupWords(const Locale('ru'));
    expect(words.everyInterval(const Duration(minutes: 1)), 'Каждую минуту');
    expect(
      words.everyInterval(const Duration(minutes: 21)),
      'Каждую 21 минуту',
    );
    expect(words.routinesMinutes(5), 'Минут');
  });

  test('intervals are said in their largest unit', () {
    expect(words.everyInterval(const Duration(days: 1)), 'Every day');
    expect(words.everyInterval(const Duration(days: 14)), 'Every 2 weeks');
    expect(words.everyInterval(const Duration(hours: 36)), 'Every 36 hours');
    expect(
      words.everyInterval(const Duration(minutes: 90)),
      'Every 90 minutes',
    );
  });

  test('the next run is counted down when it is near', () {
    String? next(Duration wait) =>
        nextRunWords(words, when, now.add(wait), now);
    expect(next(const Duration(seconds: 20)), 'Next in 1 minute');
    expect(next(const Duration(minutes: 40)), 'Next in 40 minutes');
    expect(next(const Duration(hours: 8)), 'Next: today, 17:41');
    expect(next(Duration.zero), 'Due now');
    expect(nextRunWords(words, when, null, now), isNull);
  });

  test('a row leaves success unsaid', () {
    Routine routine(RoutineResult? last, {bool isEnabled = true}) => Routine(
      machineId: 'phone',
      agentId: 'default',
      id: 'a',
      name: 'A',
      timing: const RunEvery(Duration(days: 1)),
      nextRunAt: DateTime(2026, 3, 18, 18),
      lastResult: last,
      isEnabled: isEnabled,
    );
    String? facts(Routine routine) => routineFacts(words, when, routine, now);
    expect(facts(routine(RoutineResult.ok)), 'Today, 18:00');
    expect(
      facts(routine(RoutineResult.skipped)),
      'Today, 18:00 · Last run was skipped',
    );
    expect(facts(routine(RoutineResult.running)), 'Running now');
    expect(facts(routine(RoutineResult.ok, isEnabled: false)), isNull);
  });

  test('a day on a round button is not taken for another one', () {
    List<String> week(String language) {
      final words = lookupWords(Locale(language));
      return [for (var day = 1; day <= 7; day++) words.weekdayLetter(day)];
    }

    expect(week('ru'), ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс']);
    expect(week('de'), ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So']);
    // One letter is enough where each day has its own, and usual where the
    // short names are longer.
    expect(week('es'), ['L', 'M', 'X', 'J', 'V', 'S', 'D']);
    expect(week('ja'), ['月', '火', '水', '木', '金', '土', '日']);
    expect(week('en'), ['M', 'T', 'W', 'T', 'F', 'S', 'S']);
  });
}
