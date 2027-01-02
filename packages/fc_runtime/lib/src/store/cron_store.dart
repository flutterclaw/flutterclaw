import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/cron.dart';
import 'codec.dart';
import 'state_db.dart';

/// Routines and their runs.
final class CronStore {
  CronStore(this._db);

  final StateDb _db;

  static const String _select =
      'SELECT *, (SELECT COUNT(*) FROM cron_runs '
      'WHERE job_id = cron_jobs.id AND unread = 1) AS unread_count '
      'FROM cron_jobs';

  List<CronJob> jobs({String? agentId}) => [
    for (final row in _db.select(
      '$_select WHERE (? IS NULL OR profile_name = ?) '
      'ORDER BY next_run_at IS NULL, next_run_at, name',
      [agentId, agentId],
    ))
      cronJobFromRow(row),
  ];

  CronJob? find(String id) {
    final row = _db.selectOne('$_select WHERE id = ?', [id]);
    return row == null ? null : cronJobFromRow(row);
  }

  /// Inserts or replaces a job, whole.
  CronJob save(CronJob job) {
    _db.run(
      '''
INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, state,
  deliver, model, reasoning_effort, toolsets, skills, repeat_limit, run_count,
  next_run_at, last_run_at, last_status, last_error, last_session_id,
  origin_session_id, created_at, revision, changed_by, changed_by_label,
  changed_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (id) DO UPDATE SET name = excluded.name, prompt = excluded.prompt,
  schedule = excluded.schedule, state = excluded.state,
  deliver = excluded.deliver, model = excluded.model,
  reasoning_effort = excluded.reasoning_effort, toolsets = excluded.toolsets,
  skills = excluded.skills, repeat_limit = excluded.repeat_limit,
  run_count = excluded.run_count, next_run_at = excluded.next_run_at,
  last_run_at = excluded.last_run_at, last_status = excluded.last_status,
  last_error = excluded.last_error, last_session_id = excluded.last_session_id,
  revision = excluded.revision, changed_by = excluded.changed_by,
  changed_by_label = excluded.changed_by_label,
  changed_at = excluded.changed_at''',
      [
        job.id,
        job.agentId,
        job.name,
        job.prompt,
        jsonEncode(job.schedule.toJson()),
        job.state.name,
        switch (job.deliver) {
          final target? => jsonEncode(target.toJson()),
          null => null,
        },
        job.model?.toString(),
        job.effort?.name,
        switch (job.toolsets) {
          final toolsets? => jsonEncode(toolsets),
          null => null,
        },
        jsonEncode(job.skills),
        job.repeatLimit,
        job.runCount,
        job.nextRunAt?.epochSeconds,
        job.lastRunAt?.epochSeconds,
        job.lastStatus,
        job.lastError,
        job.lastSessionId,
        job.originSessionId,
        job.createdAt.epochSeconds,
        job.revision,
        job.lastChange?.by,
        job.lastChange?.label ?? '',
        job.lastChange?.at.epochSeconds,
      ],
    );
    return find(job.id)!;
  }

  void delete(String id) => _db.run('DELETE FROM cron_jobs WHERE id = ?', [id]);

  List<CronJob> due(DateTime now) => [
    for (final row in _db.select(
      "$_select WHERE state = 'active' AND next_run_at <= ? "
      'ORDER BY next_run_at',
      [now.epochSeconds],
    ))
      cronJobFromRow(row),
  ];

  /// When the next job is due, or the next one after [after].
  DateTime? nextRunAt({DateTime? after}) => _db
      .selectOne(
        "SELECT MIN(next_run_at) AS at FROM cron_jobs WHERE state = 'active' "
        'AND (?1 IS NULL OR next_run_at > ?1)',
        [after?.epochSeconds],
      )
      ?.timeOrNull('at');

  int failureStreak(String id) => _db
      .selectOne('SELECT failure_streak FROM cron_jobs WHERE id = ?', [id])!
      .integer('failure_streak');

  void setFailureStreak(String id, int streak) => _db.run(
    'UPDATE cron_jobs SET failure_streak = ? WHERE id = ?',
    [streak, id],
  );

  /// Records the start of a run. Returns null when [requestId] already ran, so
  /// an occurrence can never run twice.
  CronRun? beginRun({
    required String id,
    required String jobId,
    required String requestId,
    required DateTime scheduledFor,
    required DateTime now,
    bool isManual = false,
    int depth = 0,
  }) {
    final inserted = _db.run(
      '''
INSERT OR IGNORE INTO cron_runs
  (id, job_id, request_id, scheduled_for, is_manual, status, started_at, depth)
VALUES (?, ?, ?, ?, ?, 'running', ?, ?)''',
      [
        id,
        jobId,
        requestId,
        scheduledFor.epochSeconds,
        if (isManual) 1 else 0,
        now.epochSeconds,
        depth,
      ],
    );
    return inserted == 0 ? null : findRun(id);
  }

  CronRun? findRun(String id) {
    final row = _db.selectOne('SELECT * FROM cron_runs WHERE id = ?', [id]);
    return row == null ? null : cronRunFromRow(row);
  }

  CronRun? findRequest(String jobId, String requestId) {
    final row = _db.selectOne(
      'SELECT * FROM cron_runs WHERE job_id = ? AND request_id = ?',
      [jobId, requestId],
    );
    return row == null ? null : cronRunFromRow(row);
  }

  /// The latest run that uses this session: the tries after a failure can go on
  /// in the same one.
  CronRun? runIn(String sessionId) {
    final row = _db.selectOne(
      'SELECT * FROM cron_runs WHERE session_id = ? '
      'ORDER BY started_at DESC LIMIT 1',
      [sessionId],
    );
    return row == null ? null : cronRunFromRow(row);
  }

  /// The job of the run that uses this session.
  String? jobOf(String sessionId) => _db
      .selectOne('SELECT job_id FROM cron_runs WHERE session_id = ?', [
        sessionId,
      ])
      ?.str('job_id');

  /// Whether a person started the run that uses this session, and not the time.
  bool isStartedByHand(String sessionId) =>
      _db.selectOne(
        'SELECT 1 FROM cron_runs WHERE session_id = ? AND is_manual = 1',
        [sessionId],
      ) !=
      null;

  void setRunSession(String id, String sessionId) => _db.run(
    'UPDATE cron_runs SET session_id = ? WHERE id = ?',
    [sessionId, id],
  );

  void endRun(
    String id, {
    required String status,
    required DateTime now,
    String? summary,
    String? error,
    bool isUnread = false,
    bool hasTold = false,
  }) => _db.run(
    'UPDATE cron_runs SET status = ?, ended_at = ?, summary = ?, error = ?, '
    'unread = ?, told = ? WHERE id = ?',
    [
      status,
      now.epochSeconds,
      summary,
      error,
      if (isUnread) 1 else 0,
      if (hasTold) 1 else 0,
      id,
    ],
  );

  /// Failures of [jobId] that nobody has read stop counting: a later run says
  /// more.
  void forgetFailures(String jobId) => _db.run(
    'UPDATE cron_runs SET unread = 0 WHERE job_id = ? AND unread = 1 '
    "AND status = 'error'",
    [jobId],
  );

  /// Results of [jobId] that nobody has read.
  List<CronRun> unreadRuns(String jobId) => [
    for (final row in _db.select(
      'SELECT * FROM cron_runs WHERE job_id = ? AND unread = 1',
      [jobId],
    ))
      cronRunFromRow(row),
  ];

  /// Returns whether there was something to mark.
  bool markRead(String jobId) =>
      _db.run(
        'UPDATE cron_runs SET unread = 0 WHERE job_id = ? AND unread = 1',
        [jobId],
      ) >
      0;

  /// The good run in [sessionId] has something to read in the app after all: its
  /// answer did not reach the chat it was for.
  void markUnread(String sessionId) => _db.run(
    "UPDATE cron_runs SET unread = 1 WHERE session_id = ? AND status = 'ok'",
    [sessionId],
  );

  /// Marks the run that has the session [sessionId]. Returns whether that
  /// changed anything.
  bool markSessionRead(String sessionId) =>
      _db.run(
        'UPDATE cron_runs SET unread = 0 WHERE session_id = ? AND unread = 1',
        [sessionId],
      ) >
      0;

  List<CronRun> runs(String jobId, {int limit = 20}) => [
    for (final row in _db.select(
      'SELECT * FROM cron_runs WHERE job_id = ? '
      'ORDER BY scheduled_for DESC, started_at DESC LIMIT ?',
      [jobId, limit],
    ))
      cronRunFromRow(row),
  ];

  /// The last runs of [jobId] that have told somebody something, the latest first.
  List<CronRun> toldRuns(String jobId, {required int limit}) => [
    for (final row in _db.select(
      'SELECT * FROM cron_runs WHERE job_id = ? AND told = 1 '
      'ORDER BY scheduled_for DESC, started_at DESC LIMIT ?',
      [jobId, limit],
    ))
      cronRunFromRow(row),
  ];

  /// When runs of [jobId] began by themselves after [since], oldest first. Those
  /// that were left out do not count.
  List<DateTime> startsSince(String jobId, DateTime since) => [
    for (final row in _db.select(
      'SELECT started_at FROM cron_runs WHERE job_id = ? AND is_manual = 0 '
      "AND status <> 'missed' AND started_at > ? ORDER BY started_at",
      [jobId, since.epochSeconds],
    ))
      row.time('started_at'),
  ];

  /// How many routines set each other off before the run [id].
  int depthOf(String id) =>
      _db
          .selectOne('SELECT depth FROM cron_runs WHERE id = ?', [id])
          ?.integer('depth') ??
      0;

  /// The runs of agent [agentId] that were going on at [at], with how many
  /// routines had set each other off before them.
  List<({String jobId, int depth})> runsAt(String agentId, DateTime at) => [
    for (final row in _db.select(
      'SELECT job_id, depth FROM cron_runs WHERE started_at <= ?2 '
      'AND (ended_at IS NULL OR ended_at >= ?2) AND job_id IN '
      '(SELECT id FROM cron_jobs WHERE profile_name = ?1)',
      [agentId, at.epochSeconds],
    ))
      (jobId: row.str('job_id'), depth: row.integer('depth')),
  ];

  /// Runs that were going on when an earlier process ended.
  List<CronRun> get unfinishedRuns => [
    for (final row in _db.select(
      "SELECT * FROM cron_runs WHERE status = 'running' ORDER BY started_at",
    ))
      cronRunFromRow(row),
  ];

  /// Keeps the last ten of each job that have told something, however old they
  /// are: the next run needs them, see `EarlierRuns`.
  int prune({required DateTime before}) => _db.run(
    "DELETE FROM cron_runs WHERE status <> 'running' AND scheduled_for < ? "
    'AND (told = 0 OR scheduled_for < (SELECT newer.scheduled_for '
    'FROM cron_runs AS newer WHERE newer.job_id = cron_runs.job_id '
    'AND newer.told = 1 ORDER BY newer.scheduled_for DESC LIMIT 1 OFFSET 9))',
    [before.epochSeconds],
  );
}
