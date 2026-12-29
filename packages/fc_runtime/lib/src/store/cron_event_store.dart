import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'codec.dart';
import 'state_db.dart';

/// Something that happened and that a routine waited for.
@immutable
final class CronEvent {
  const CronEvent({
    required this.key,
    required this.at,
    required this.source,
    required this.headline,
    this.content = '',
    this.depth = 0,
  });

  /// The same key happens once for each routine, however often it is reported.
  final String key;
  final DateTime at;

  /// Where [content] comes from, for the mark around it.
  final String source;

  /// What happened, in words of ours for the model.
  final String headline;

  /// Text of strangers.
  final String content;

  /// How many routines set each other off before this.
  final int depth;

  CronEvent withContent(String content) => CronEvent(
    key: key,
    at: at,
    source: source,
    headline: headline,
    content: content,
    depth: depth,
  );
}

/// What is known about the thing a routine watches.
@immutable
final class CronWatch {
  const CronWatch({
    this.lookedAt,
    this.changedAt,
    this.failures = 0,
    this.failingSince,
    this.problem,
    this.limitedUntil,
    this.hookHash,
    this.marks,
    this.content,
  });

  final DateTime? lookedAt;
  final DateTime? changedAt;

  /// Looks in a row that failed.
  final int failures;
  final DateTime? failingSince;
  final String? problem;

  /// Set when a routine ran as often as it may in a day.
  final DateTime? limitedUntil;
  final String? hookHash;

  /// What a server or the file system told to recognize the same state again.
  final JsonMap? marks;

  /// The text that was seen last. Null before the first look.
  final String? content;

  /// After a look at [now] that worked. Without [content] everything is as
  /// before.
  CronWatch seen(DateTime now, {JsonMap? marks, String? content}) => CronWatch(
    lookedAt: now,
    changedAt: changedAt,
    limitedUntil: limitedUntil,
    hookHash: hookHash,
    marks: marks ?? this.marks,
    content: content ?? this.content,
  );

  /// After a look at [now] that found nothing to compare.
  CronWatch failed(DateTime now, String problem) => CronWatch(
    lookedAt: now,
    changedAt: changedAt,
    failures: failures + 1,
    failingSince: failingSince ?? now,
    problem: problem,
    limitedUntil: limitedUntil,
    hookHash: hookHash,
    marks: marks,
    content: content,
  );
}

/// What has happened for routines, and what they saw last.
final class CronEventStore {
  CronEventStore(this._db);

  final StateDb _db;

  /// False when it was there already.
  bool add(String jobId, CronEvent event) =>
      _db.run(
        '''
INSERT OR IGNORE INTO cron_events
  (job_id, event_key, happened_at, depth, source, headline, content)
VALUES (?, ?, ?, ?, ?, ?, ?)''',
        [
          jobId,
          event.key,
          event.at.epochSeconds,
          event.depth,
          event.source,
          event.headline,
          event.content,
        ],
      ) >
      0;

  /// When [headline] happened last for [jobId].
  DateTime? lastTime(String jobId, String headline) => _db
      .selectOne(
        'SELECT MAX(happened_at) AS at FROM cron_events '
        'WHERE job_id = ? AND headline = ?',
        [jobId, headline],
      )
      ?.timeOrNull('at');

  int waitingCount(String jobId) => _db
      .selectOne(
        'SELECT COUNT(*) AS count FROM cron_events '
        'WHERE job_id = ? AND run_id IS NULL',
        [jobId],
      )!
      .integer('count');

  /// How long the texts together are that wait for [jobId].
  int waitingLength(String jobId) => _db
      .selectOne(
        'SELECT COALESCE(SUM(LENGTH(content)), 0) AS length FROM cron_events '
        'WHERE job_id = ? AND run_id IS NULL',
        [jobId],
      )!
      .integer('length');

  /// Oldest first.
  List<CronEvent> waiting(String jobId) => _read(
    'SELECT * FROM cron_events WHERE job_id = ? AND run_id IS NULL ORDER BY id',
    jobId,
  );

  /// What made the run [runId] start, oldest first.
  List<CronEvent> ofRun(String runId) =>
      _read('SELECT * FROM cron_events WHERE run_id = ? ORDER BY id', runId);

  List<CronEvent> _read(String sql, String id) => [
    for (final row in _db.select(sql, [id]))
      CronEvent(
        key: row.str('event_key'),
        at: row.time('happened_at'),
        depth: row.integer('depth'),
        source: row.str('source'),
        headline: row.str('headline'),
        content: row.str('content'),
      ),
  ];

  /// Everything that waits for [jobId] belongs to [runId] now.
  void take(String jobId, String runId) => _db.run(
    'UPDATE cron_events SET run_id = ? WHERE job_id = ? AND run_id IS NULL',
    [runId, jobId],
  );

  /// What [runId] took waits again.
  void giveBack(String runId) =>
      _db.run('UPDATE cron_events SET run_id = NULL WHERE run_id = ?', [runId]);

  /// What waits for [jobId] is not of interest any more.
  void drop(String jobId) => _db.run(
    'DELETE FROM cron_events WHERE job_id = ? AND run_id IS NULL',
    [jobId],
  );

  int prune({required DateTime before}) => _db.run(
    'DELETE FROM cron_events WHERE run_id IS NOT NULL AND happened_at < ?',
    [before.epochSeconds],
  );

  CronWatch? watch(String jobId) {
    final row = _db.selectOne('SELECT * FROM cron_watches WHERE job_id = ?', [
      jobId,
    ]);
    return row == null
        ? null
        : CronWatch(
            lookedAt: row.timeOrNull('looked_at'),
            changedAt: row.timeOrNull('changed_at'),
            failures: row.integer('failures'),
            failingSince: row.timeOrNull('failing_since'),
            problem: row.strOrNull('problem'),
            limitedUntil: row.timeOrNull('limited_until'),
            hookHash: row.strOrNull('hook_hash'),
            marks: tryDecodeJsonObject(row.strOrNull('marks') ?? ''),
            content: row.strOrNull('content'),
          );
  }

  void saveWatch(String jobId, CronWatch watch) => _db.run(
    '''
INSERT OR REPLACE INTO cron_watches (job_id, looked_at, changed_at, failures,
  failing_since, problem, limited_until, hook_hash, marks, content)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
    [
      jobId,
      watch.lookedAt?.epochSeconds,
      watch.changedAt?.epochSeconds,
      watch.failures,
      watch.failingSince?.epochSeconds,
      watch.problem,
      watch.limitedUntil?.epochSeconds,
      watch.hookHash,
      switch (watch.marks) {
        final marks? => jsonEncode(marks),
        null => null,
      },
      watch.content,
    ],
  );

  /// Something happened for [jobId] at [at].
  void noteChange(String jobId, DateTime at) => _db.run(
    'INSERT INTO cron_watches (job_id, changed_at) VALUES (?1, ?2) '
    'ON CONFLICT (job_id) DO UPDATE SET changed_at = ?2',
    [jobId, at.epochSeconds],
  );

  void limit(String jobId, DateTime? until) => _db.run(
    'INSERT INTO cron_watches (job_id, limited_until) VALUES (?1, ?2) '
    'ON CONFLICT (job_id) DO UPDATE SET limited_until = ?2',
    [jobId, until?.epochSeconds],
  );

  void setHookHash(String jobId, String? hash) => _db.run(
    'INSERT INTO cron_watches (job_id, hook_hash) VALUES (?1, ?2) '
    'ON CONFLICT (job_id) DO UPDATE SET hook_hash = ?2',
    [jobId, hash],
  );

  /// The keys of all webhooks stop working.
  void forgetHooks() => _db.run('UPDATE cron_watches SET hook_hash = NULL');
}
