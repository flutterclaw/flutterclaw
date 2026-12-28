import 'package:fc_core/fc_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../api/cron.dart';
import '../api/refusal.dart';
import '../services/cron/cron_expression.dart';
import '../services/cron/local_cron.dart';
import '../services/cron/schedule_times.dart';
import '../services/shared/names.dart';
import '../services/shared/text.dart';
import 'agent_documents.dart';
import 'agent_import.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';

/// Brings over the routines. None of them runs for a time that passed while the
/// app was being updated.
final class RoutineImport {
  RoutineImport(this._files, this._home, this._journal, this._now);

  static const int _maxPrompt = 20000;

  /// For a paused routine whose own schedule cannot be stored.
  static const CronSchedule _anySchedule = RunOnCron('0 9 * * *');

  final LegacyFiles _files;
  final NewHome _home;
  final MigrationJournal _journal;
  final DateTime _now;

  final Set<String> _ids = {};
  final Set<String> _legacyIds = {};

  int get count => _ids.length;

  /// [agents] begins with the active one, whose routines were the only ones that
  /// ran. [sessionOfJob] has the conversation of a routine by its old id.
  Future<void> run(
    List<PlannedAgent> agents, {
    required JsonMap heartbeat,
    required Map<String, String> sessionOfJob,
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
          _job(json, agent, isDormant: index > 0, sessionOfJob: sessionOfJob);
        });
      }
    }
    for (final agent in agents) {
      final path = '${agent.legacy.workspace}/HEARTBEAT.md';
      await _journal.guard(path, () => _heartbeat(path, agent, heartbeat));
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
  }) {
    final legacyId = json.text('id');
    // A workspace could be a copy of another one, routines included.
    if (legacyId != null && !_legacyIds.add(legacyId)) return;
    final prompt = json.str('task')?.trim() ?? '';
    final name = json.text('name') ?? prompt;
    final repeats = json.boolean('repeat') ?? true;
    var (schedule, issue) = _scheduleOf(json, repeats: repeats);
    if (prompt.isEmpty || prompt.length > _maxPrompt) {
      issue = RoutineIssue.task;
    } else if (_ids.length >= LocalCron.maxJobs) {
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
    final job = _save(
      legacyId: legacyId,
      agentId: agent.id,
      name: name.isEmpty ? agent.name : name,
      prompt: _promptOf(prompt),
      schedule: schedule,
      isActive: isActive,
      createdAt: legacyTime(json['created_at']),
      runCount: (json.integer('run_count') ?? 0).clamp(0, 1 << 31),
      lastRunAt: lastRun,
      lastStatus: lastRun == null ? null : status,
      lastSessionId: sessionOfJob[legacyId],
    );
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
    return fields.length == 5 &&
        [fields[2], fields[4]].any((field) => field != '*' && field != '?');
  }

  static String _promptOf(String prompt) => prompt.isEmpty
      ? '(empty)'
      : prompt.length <= _maxPrompt
      ? prompt
      : shorten(prompt, _maxPrompt);

  (CronSchedule, RoutineIssue?) _scheduleOf(
    JsonMap json, {
    required bool repeats,
  }) {
    final seconds = json.integer('interval_seconds');
    final expression = json.text('cron_expression');
    if (!repeats) {
      final at = legacyTime(json['next_run_at']);
      if (at != null) {
        return (RunOnce(at), at.isAfter(_now) ? null : RoutineIssue.missed);
      }
      return (_scheduleFrom(expression, seconds) ?? _anySchedule, .schedule);
    }
    final schedule = _scheduleFrom(expression, seconds);
    if (schedule == null) return (_anySchedule, .schedule);
    final hasBoth =
        schedule is RunOnCron && _needsBothDays(schedule.expression);
    return (schedule, hasBoth ? RoutineIssue.dayAndWeekday : null);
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

  void _heartbeat(String path, PlannedAgent agent, JsonMap settings) {
    final text = _files.readText(path);
    if (text == null || isUntouchedTemplate(text)) return;
    final tasks = [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty &&
            !line.trim().startsWith('#') &&
            !line.trim().startsWith('//'))
          line.trimRight(),
    ].join('\n').trim();
    if (tasks.isEmpty) return;
    final minutes = (settings.integer('interval') ?? 30).clamp(5, 1440);
    final job = _save(
      legacyId: null,
      agentId: agent.id,
      name: 'Heartbeat',
      prompt: _promptOf(tasks),
      schedule: RunEvery(Duration(minutes: minutes)),
      isActive: false,
    );
    _journal.note(MigrationNoticeKind.heartbeatIsRoutine, {
      'job': job.id,
      'agent': agent.id,
    });
  }

  CronJob _save({
    required String? legacyId,
    required String agentId,
    required String name,
    required String prompt,
    required CronSchedule schedule,
    required bool isActive,
    DateTime? createdAt,
    int runCount = 0,
    DateTime? lastRunAt,
    String? lastStatus,
    String? lastSessionId,
  }) {
    final id = uniqueId(
      idFromName(
        legacyId ?? '$agentId-heartbeat',
        fallback: 'routine',
        maxLength: 48,
      ),
      _ids.contains,
    );
    _ids.add(id);
    final created = createdAt == null || createdAt.isAfter(_now)
        ? _now
        : createdAt;
    return _home.cron.save(
      CronJob(
        id: id,
        agentId: agentId,
        name: shorten(oneLine(name), 60),
        prompt: prompt,
        schedule: schedule,
        createdAt: created,
        state: isActive ? CronJobState.active : CronJobState.paused,
        runCount: runCount,
        nextRunAt: isActive ? _next(schedule, created) : null,
        lastRunAt: lastRunAt,
        lastStatus: lastStatus,
        lastSessionId: lastSessionId,
      ),
    );
  }

  /// The next time after now, in the zone the phone is in.
  DateTime? _next(CronSchedule schedule, DateTime createdAt) {
    if (schedule is! RunOnCron) {
      return const ScheduleTimes(phoneZone: null)
          .next(schedule, after: _now, anchor: createdAt);
    }
    // Version 1 did not store the name of the zone, and only its rules are
    // known here. So the clock on the wall is taken for UTC and back.
    final wall = _now.toLocal();
    final next = CronExpression.parse(schedule.expression).nextAfter(
      DateTime.utc(
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
      ),
      tz.UTC,
    );
    return next == null
        ? null
        : DateTime(
            next.year,
            next.month,
            next.day,
            next.hour,
            next.minute,
          ).toUtc();
  }
}
