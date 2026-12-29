import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/cron.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../services/cron/cron_expression.dart';
import '../services/cron/heartbeat_routine.dart';
import '../services/cron/schedule_times.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/text.dart';
import 'agent_documents.dart';
import 'agent_import.dart';
import 'automation_import.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'routine_writer.dart';

/// Brings over the routines. One that repeats does not run for a time that
/// passed while the app was being updated. One with a single date that is over
/// runs at the first start, as version 1 did it, however late: a reminder the
/// user waits for must not get lost.
final class RoutineImport {
  RoutineImport(this._files, this._home, this._journal, this._now);

  /// For a paused routine whose own schedule cannot be stored.
  static const CronSchedule _anySchedule = RunOnCron('0 9 * * *');

  final LegacyFiles _files;
  final NewHome _home;
  final MigrationJournal _journal;
  final DateTime _now;

  late final RoutineWriter _writer = RoutineWriter(_home, _now);
  final Set<String> _legacyIds = {};

  int get count => _writer.count;

  /// The routines whose results version 1 sent into chats, by their new ids with
  /// their revisions.
  final Map<String, int> withResults = {};

  /// [agents] begins with the active one, whose routines were the only ones that
  /// ran. [sessionOfJob] has the conversation of a routine by its old id. Results
  /// go to [deliver].
  Future<void> run(
    List<PlannedAgent> agents, {
    required JsonMap heartbeat,
    required Map<String, String> sessionOfJob,
    DeliveryTarget? deliver,
  }) async {
    for (final (index, agent) in agents.indexed) {
      final path = '${agent.legacy.workspace}/cron/jobs.json';
      final file = _files.readJson(path);
      if (file.isDamaged && file.value == null) _journal.unreadable(path);
      final jobs = switch (file.value) {
        final Map<Object?, Object?> map => map['jobs'],
        final value => value,
      };
      for (final json in objectsIn(jobs)) {
        await _journal.guard(path, () {
          _job(
            json,
            agent,
            isDormant: index > 0,
            sessionOfJob: sessionOfJob,
            deliver: deliver,
          );
        });
      }
    }
    for (final (index, agent) in agents.indexed) {
      final path = '${agent.legacy.workspace}/HEARTBEAT.md';
      await _journal.guard(
        path,
        () => _heartbeat(path, agent, heartbeat, isDormant: index > 0),
      );
    }
    final automations = AutomationImport(_files, _writer, _journal);
    for (final (index, agent) in agents.indexed) {
      await automations.run(agent, isDormant: index > 0);
    }
    // The runtime computes the next times again when it learns that the phone is
    // in another zone than this one, which does not exist.
    _home.meta.write('cron.time_zone', 'version-1');
  }

  void _job(
    JsonMap json,
    PlannedAgent agent, {
    required bool isDormant,
    required Map<String, String> sessionOfJob,
    required DeliveryTarget? deliver,
  }) {
    final legacyId = json.text('id');
    // A workspace could be a copy of another one, routines included.
    if (legacyId != null && !_legacyIds.add(legacyId)) return;
    final prompt = json.str('task')?.trim() ?? '';
    final name = json.text('name') ?? prompt;
    final repeats = json.boolean('repeat') ?? true;
    var (schedule, issue) = _scheduleOf(json, repeats: repeats);
    if (prompt.isEmpty || prompt.length > RoutineWriter.maxPrompt) {
      issue = RoutineIssue.task;
    } else if (_writer.isFull) {
      issue = RoutineIssue.tooMany;
    }
    if (isDormant) issue ??= RoutineIssue.dormant;

    final wasOn = json.boolean('enabled') ?? true;
    final isActive = wasOn && issue == null;
    final status = switch (json.str('last_status')) {
      'success' => 'ok',
      'failed' => 'error',
      'running' => 'interrupted',
      _ => null,
    };
    final lastRun = legacyTime(json['last_run_at']);
    final job = _writer.save(
      legacyId: legacyId ?? agent.id,
      agentId: agent.id,
      name: name.isEmpty ? agent.name : name,
      prompt: RoutineWriter.promptOf(prompt),
      schedule: schedule,
      isActive: isActive,
      deliver: deliver,
      createdAt: legacyTime(json['created_at']),
      runCount: (json.integer('run_count') ?? 0).clamp(0, 1 << 31),
      lastRunAt: lastRun,
      lastStatus: lastRun == null ? null : status,
      lastSessionId: sessionOfJob[legacyId],
    );
    withResults[job.id] = job.revision;
    if (wasOn && issue != null) {
      _journal.note(MigrationNoticeKind.routinePaused, {
        'job': job.id,
        'agent': agent.id,
        'reason': issue.name,
      });
    }
    if (isActive && _wasDailyBefore(schedule)) {
      _journal.note(MigrationNoticeKind.routineOnItsDays, {
        'job': job.id,
        'agent': agent.id,
      });
    }
  }

  /// Version 1 took a day of the month without limits for a match of the weekday,
  /// and the other way around, so it ran every day.
  static bool _wasDailyBefore(CronSchedule schedule) {
    if (schedule is! RunOnCron) return false;
    final fields = schedule.expression.split(' ');
    return fields.length == 5 && (fields[2] == '*') != (fields[4] == '*');
  }

  (CronSchedule, RoutineIssue?) _scheduleOf(
    JsonMap json, {
    required bool repeats,
  }) {
    final seconds = json.integer('interval_seconds');
    final expression = json.text('cron_expression');
    if (!repeats) {
      final at = legacyTime(json['next_run_at']);
      if (at != null) {
        // Version 1 removed it once it was done, so what is still there was not.
        final mayBeDone = json.str('last_status') == 'running';
        return (RunOnce(at), mayBeDone ? RoutineIssue.missed : null);
      }
      return (_scheduleFrom(expression, seconds) ?? _anySchedule, .schedule);
    }
    final schedule = _scheduleFrom(expression, seconds);
    if (schedule == null) return (_anySchedule, .schedule);
    if (schedule is! RunOnCron || !_needsBothDays(schedule.expression)) {
      return (schedule, null);
    }
    return switch (_withBothDays(schedule.expression)) {
      final expression? => (RunOnCron(expression), null),
      null => (schedule, RoutineIssue.dayAndWeekday),
    };
  }

  /// The same days in the way cron says that both have to match, which is a
  /// field that begins with `*`: `1-7 * 1`, the first Monday of the month, is
  /// `*/31,1-7 * 1`. Null when it cannot say it: such a field always has the
  /// first of the month, or Sunday.
  static String? _withBothDays(String expression) {
    final cron = CronExpression.parse(expression);
    final fields = [...cron.fields];
    if (cron.days.first == 1) {
      fields[CronField.day.index] = '*/31,${fields[CronField.day.index]}';
    } else if (cron.weekdays.contains(0)) {
      final field = CronField.weekday.index;
      fields[field] = '*/7,${fields[field]}';
    } else {
      return null;
    }
    return fields.join(' ');
  }

  /// Null when version 2 could not run it.
  CronSchedule? _scheduleFrom(String? expression, int? seconds) {
    final CronSchedule schedule;
    if (expression != null) {
      schedule = RunOnCron(oneLine(expression));
    } else if (seconds != null && seconds > 0 && seconds < 1 << 40) {
      schedule = RunEvery(Duration(minutes: (seconds / 60).ceil()));
    } else {
      return null;
    }
    try {
      const ScheduleTimes(phoneZone: null).check(schedule, now: _now);
      return schedule;
    } on RuntimeRefusal {
      return null;
    }
  }

  static bool _needsBothDays(String expression) {
    final fields = expression.split(' ');
    bool isRestricted(String field) =>
        !field.startsWith('*') && !field.startsWith('?');
    return fields.length == 5 &&
        isRestricted(fields[2]) &&
        isRestricted(fields[4]);
  }

  /// The document goes along and stays what the routine follows, because the
  /// agent and the user both write in it.
  void _heartbeat(
    String path,
    PlannedAgent agent,
    JsonMap settings, {
    required bool isDormant,
  }) {
    final text = _files.readText(path);
    if (text == null || isUntouchedTemplate(text)) return;
    final hasTasks = text
        .split('\n')
        .map((line) => line.trim())
        .any(
          (line) =>
              line.isNotEmpty &&
              !line.startsWith('#') &&
              !line.startsWith('//'),
        );
    if (!hasTasks) return;
    writeTextAtomically(
      p.join(_home.agentHome(agent.id), 'workspace', HeartbeatRoutine.document),
      '${text.trim()}\n',
    );
    final minutes = settings.integer('interval') ?? 30;
    // Nothing ran for agents that were not active, or with an interval of 0.
    final isOn =
        !isDormant &&
        !_writer.isFull &&
        (settings.boolean('enabled') ?? true) &&
        minutes > 0;
    final job = _writer.save(
      legacyId: '${agent.id}-heartbeat',
      agentId: agent.id,
      name: 'Heartbeat',
      prompt: HeartbeatRoutine.prompt,
      schedule: RunEvery(Duration(minutes: minutes.clamp(5, 1440))),
      isActive: isOn,
    );
    _journal.note(MigrationNoticeKind.heartbeatIsRoutine, {
      'job': job.id,
      'agent': agent.id,
      'isOn': isOn,
    });
  }
}
