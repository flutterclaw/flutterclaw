import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';

import '../shown_language.dart';

final class SampleRoutines {
  SampleRoutines(this.now);

  final DateTime now;

  static final String _atLimit = shownText(
    'The provider has a limit that was reached.',
    (say) => say(
      'The limit of the AI provider is reached. This passes by itself after '
      'some time.',
    ),
  );

  static final String _tooSlow = shownText(
    'The provider did not answer in time.',
    (say) => say('The model did not finish its answer.'),
  );

  DateTime _today(int hour, [int minute = 0, int days = 0]) =>
      DateTime(now.year, now.month, now.day + days, hour, minute);

  /// The same on the clocks of Berlin, in winter.
  DateTime _inBerlin(int hour, [int days = 0]) =>
      DateTime.utc(now.year, now.month, now.day + days, hour - 1).toLocal();

  void fillPhone(FakeRoutineBook book) {
    Routine routine(
      String id,
      String name,
      RoutineTiming timing, {
      String agentId = 'default',
      String prompt = '',
      bool isEnabled = true,
      bool isDone = false,
      DateTime? next,
      DateTime? last,
      RoutineResult? result,
      String? error,
      String? deliverTo,
    }) => Routine(
      machineId: book.machineId,
      agentId: agentId,
      id: id,
      name: name,
      timing: timing,
      prompt: prompt,
      isEnabled: isEnabled,
      isDone: isDone,
      nextRunAt: next,
      lastRunAt: last,
      lastResult: result,
      lastError: error,
      deliverTo: deliverTo,
    );

    book.all.value = [
      routine(
        'briefing',
        'Morning briefing',
        const RunByCron('30 7 * * 1-5'),
        prompt:
            'Tell me the weather, my appointments and what is left over from '
            'yesterday. At most ten lines.',
        next: _today(7, 30, 1),
        last: _today(7, 30),
        result: RoutineResult.ok,
      ),
      routine(
        'plants',
        'Water the plants',
        const RunEvery(Duration(days: 3)),
        prompt: 'Remind me to water the plants, with the names of those due.',
        next: _today(18),
        last: _today(18, 0, -3),
        result: RoutineResult.ok,
        deliverTo: 'telegram:5521007',
      ),
      routine(
        'flights',
        'Prices to Lisbon',
        const RunByCron('0 9 * * *'),
        agentId: 'nova',
        prompt: 'Check the price of the train and the flight on May 14.',
        next: _today(9, 0, 1),
        last: _today(9),
        result: RoutineResult.failed,
        error: _atLimit,
      ),
      routine(
        'review',
        'Weekly review',
        const RunByCron('0 17 * * 5'),
        prompt: 'What did I finish this week?',
        isEnabled: false,
        last: _today(17, 0, -5),
        result: RoutineResult.ok,
      ),
      routine(
        'passport',
        'Passport',
        RunOnce(_today(10, 0, -2)),
        prompt: 'Remind me to pick up the passport.',
        isDone: true,
        last: _today(10, 0, -2),
        result: RoutineResult.ok,
      ),
    ];
    book.history['briefing'] = [
      for (var day = 0; day < 5; day++)
        RoutineRun(
          id: 'briefing-$day',
          result: day == 3 ? RoutineResult.failed : RoutineResult.ok,
          startedAt: _today(7, 30, -day),
          duration: Duration(seconds: 34 + day * 7),
          summary: day == 3
              ? null
              : '12 °C and dry. Two appointments, the first at 11:00.',
          error: day == 3 ? _tooSlow : null,
          chat: ChatRef(
            machineId: book.machineId,
            agentId: 'default',
            chatId: 'briefing-run-$day',
          ),
        ),
    ];
    book.history['flights'] = [
      RoutineRun(
        id: 'flights-0',
        result: RoutineResult.failed,
        startedAt: _today(9),
        duration: const Duration(seconds: 3),
        error: _atLimit,
      ),
    ];
  }

  List<Routine> ofStudio() => [
    Routine(
      machineId: 'studio',
      agentId: 'rune',
      id: 'backup',
      name: 'Check the backup',
      timing: const RunByCron('0 3 * * *', timeZone: 'Europe/Berlin'),
      prompt: 'Look at the log of last night.',
      nextRunAt: _inBerlin(3, 1),
      lastRunAt: _inBerlin(3),
      lastResult: RoutineResult.ok,
    ),
  ];

  void addRunsOfStudio(FakeRoutineBook book) => book.history['backup'] = [
    RoutineRun(
      id: 'backup-0',
      result: RoutineResult.ok,
      startedAt: _inBerlin(3),
      duration: const Duration(minutes: 1, seconds: 12),
      summary: 'All 214 files are there.',
    ),
  ];
}
