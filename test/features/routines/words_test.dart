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
    expect(next(const Duration(hours: 8)), 'Next: Today, 17:41');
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
}
