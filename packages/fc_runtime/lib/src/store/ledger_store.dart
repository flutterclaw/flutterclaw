import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/catalog.dart';
import '../api/channel.dart';
import '../api/cron.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import 'codec.dart';
import 'state_db.dart';

/// Small values, and the counter of process starts.
final class MetaStore {
  MetaStore(this._db);

  final StateDb _db;

  String? read(String key) => _db
      .selectOne('SELECT value FROM state_meta WHERE key = ?', [key])
      ?.str('value');

  void write(String key, String? value) => value == null
      ? _db.run('DELETE FROM state_meta WHERE key = ?', [key])
      : _db.run(
          'INSERT INTO state_meta (key, value) VALUES (?, ?) '
          'ON CONFLICT (key) DO UPDATE SET value = excluded.value',
          [key, value],
        );

  Map<String, String> readAll(String prefix) => {
    for (final row in _db.select(
      r"SELECT key, value FROM state_meta WHERE key LIKE ? ESCAPE '\' "
      'ORDER BY key',
      ['${prefix.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%'],
    ))
      row.str('key'): row.str('value'),
  };

  /// Starts a new epoch. `wasClean` tells whether the previous process ended by
  /// [endEpoch]; it is true for a new database.
  ({int epoch, bool wasClean}) beginEpoch({
    required String instanceId,
    required DateTime now,
  }) => _db.transaction(() {
    final previous = _db.selectOne('SELECT * FROM runtime_epoch');
    final epoch = (previous?.integer('epoch') ?? 0) + 1;
    _db.run(
      '''
INSERT INTO runtime_epoch (singleton, epoch, instance_id, started_at)
VALUES (1, ?, ?, ?)
ON CONFLICT (singleton) DO UPDATE SET epoch = excluded.epoch,
  instance_id = excluded.instance_id, started_at = excluded.started_at,
  clean_shutdown = 0''',
      [epoch, instanceId, now.epochSeconds],
    );
    return (epoch: epoch, wasClean: previous?.flag('clean_shutdown') ?? true);
  });

  void endEpoch() => _db.run('UPDATE runtime_epoch SET clean_shutdown = 1');
}

/// Results of session mutations, kept so that a retry gets the same answer.
final class ReceiptStore {
  ReceiptStore(this._db);

  final StateDb _db;

  /// The stored receipt, or null for a new request. Refuses a request id that
  /// was used for something else.
  JsonMap? find({
    required String principalId,
    required String sessionId,
    required String requestId,
    required String digest,
  }) {
    final row = _db.selectOne(
      'SELECT digest, receipt_json FROM mutation_receipts '
      'WHERE principal_id = ? AND session_id = ? AND request_id = ?',
      [principalId, sessionId, requestId],
    );
    if (row == null) return null;
    if (row.str('digest') != digest) {
      throw const RuntimeRefusal(
        RefusalReason.admissionConflict,
        field: 'request_id',
        detail: 'This request id was used for a different change.',
      );
    }
    return tryDecodeJsonObject(row.str('receipt_json'));
  }

  void save({
    required String principalId,
    required String sessionId,
    required String requestId,
    required String digest,
    required JsonMap receipt,
    required DateTime now,
  }) => _db.run(
    'INSERT INTO mutation_receipts '
    '(principal_id, session_id, request_id, digest, receipt_json, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      principalId,
      sessionId,
      requestId,
      digest,
      jsonEncode(receipt),
      now.epochSeconds,
    ],
  );

  int prune({required DateTime before}) => _db.run(
    'DELETE FROM mutation_receipts WHERE created_at < ?',
    [before.epochSeconds],
  );
}

/// Messages to channels and what became of them.
final class DeliveryStore {
  DeliveryStore(this._db, this._codec);

  final StateDb _db;
  final StoreCodec _codec;

  Delivery enqueue(
    OutgoingMessage message, {
    required String id,
    required DateTime now,
    String? sessionId,
    String? admissionId,
  }) {
    _db.run(
      '''
INSERT INTO deliveries (id, session_id, admission_id, channel, message_json,
  status, next_attempt_at, created_at, updated_at)
VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?)''',
      [
        id,
        sessionId,
        admissionId,
        message.target.channel,
        jsonEncode(_codec.outgoingToJson(message)),
        now.epochSeconds,
        now.epochSeconds,
        now.epochSeconds,
      ],
    );
    return find(id)!;
  }

  Delivery? find(String id) {
    final row = _db.selectOne('SELECT * FROM deliveries WHERE id = ?', [id]);
    return row == null ? null : _codec.deliveryFromRow(row);
  }

  /// Everything that is not finished, oldest first.
  List<Delivery> get open => [
    for (final row in _db.select(
      "SELECT * FROM deliveries WHERE status IN ('pending', 'sending', "
      "'failed', 'unknown') ORDER BY created_at, rowid",
    ))
      _codec.deliveryFromRow(row),
  ];

  /// Pending messages whose time has come, oldest first.
  List<Delivery> due(DateTime now, {int limit = 20}) => [
    for (final row in _db.select(
      "SELECT * FROM deliveries WHERE status = 'pending' "
      'AND next_attempt_at <= ? ORDER BY created_at, rowid LIMIT ?',
      [now.epochSeconds, limit],
    ))
      _codec.deliveryFromRow(row),
  ];

  /// Everything that waits to be sent, also what is not due yet, oldest first.
  List<Delivery> get pending => [
    for (final row in _db.select(
      "SELECT * FROM deliveries WHERE status = 'pending' "
      'ORDER BY created_at, rowid',
    ))
      _codec.deliveryFromRow(row),
  ];

  DateTime? get nextAttemptAt => _db
      .selectOne(
        'SELECT MIN(next_attempt_at) AS at FROM deliveries '
        "WHERE status = 'pending'",
      )
      ?.timeOrNull('at');

  void markSending(String id, {required DateTime now}) => _db.run(
    "UPDATE deliveries SET status = 'sending', attempts = attempts + 1, "
    'updated_at = ? WHERE id = ?',
    [now.epochSeconds, id],
  );

  void finish(
    String id,
    DeliveryStatus status, {
    required DateTime now,
    List<String> externalIds = const [],
    String? error,
  }) => _db.run(
    'UPDATE deliveries SET status = ?, external_ids = ?, error = ?, '
    'next_attempt_at = NULL, updated_at = ? WHERE id = ?',
    [
      status.name,
      if (externalIds.isEmpty) null else jsonEncode(externalIds),
      error,
      now.epochSeconds,
      id,
    ],
  );

  /// Puts a message back until [until]. [countsAttempt] is false when the
  /// attempt says nothing about the message, such as a rate limit.
  void postpone(
    String id, {
    required DateTime until,
    required DateTime now,
    String? error,
    bool countsAttempt = true,
  }) => _db.run(
    "UPDATE deliveries SET status = 'pending', next_attempt_at = ?, "
    'error = ?, updated_at = ?, attempts = attempts - ? WHERE id = ?',
    [
      until.epochSeconds,
      error,
      now.epochSeconds,
      if (countsAttempt) 0 else 1,
      id,
    ],
  );

  /// Lets a message start over as if it was new, at the end of its queue.
  void restart(String id, {required DateTime now}) => _db.run(
    "UPDATE deliveries SET status = 'pending', attempts = 0, error = NULL, "
    'next_attempt_at = ?, created_at = ?, updated_at = ? WHERE id = ?',
    [now.epochSeconds, now.epochSeconds, now.epochSeconds, id],
  );

  /// Messages that were on their way when an earlier process ended. They may
  /// have arrived.
  int markInterrupted({required DateTime now}) => _db.run(
    "UPDATE deliveries SET status = 'unknown', next_attempt_at = NULL, "
    "error = 'The app was closed while sending', updated_at = ? "
    "WHERE status = 'sending'",
    [now.epochSeconds],
  );

  void delete(String id) =>
      _db.run('DELETE FROM deliveries WHERE id = ?', [id]);

  int prune({required DateTime before}) => _db.run(
    "DELETE FROM deliveries WHERE status = 'sent' AND updated_at < ?",
    [before.epochSeconds],
  );
}

final class CronStore {
  CronStore(this._db);

  final StateDb _db;

  List<CronJob> jobs({String? agentId}) => [
    for (final row in _db.select(
      'SELECT * FROM cron_jobs WHERE (? IS NULL OR profile_name = ?) '
      'ORDER BY next_run_at IS NULL, next_run_at, name',
      [agentId, agentId],
    ))
      cronJobFromRow(row),
  ];

  CronJob? find(String id) {
    final row = _db.selectOne('SELECT * FROM cron_jobs WHERE id = ?', [id]);
    return row == null ? null : cronJobFromRow(row);
  }

  /// Inserts or replaces a job, whole.
  CronJob save(CronJob job) {
    _db.run(
      '''
INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, state,
  deliver, model, reasoning_effort, toolsets, skills, repeat_limit, run_count,
  next_run_at, last_run_at, last_status, last_error, last_session_id,
  origin_session_id, created_at, revision)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (id) DO UPDATE SET name = excluded.name, prompt = excluded.prompt,
  schedule = excluded.schedule, state = excluded.state,
  deliver = excluded.deliver, model = excluded.model,
  reasoning_effort = excluded.reasoning_effort, toolsets = excluded.toolsets,
  skills = excluded.skills, repeat_limit = excluded.repeat_limit,
  run_count = excluded.run_count, next_run_at = excluded.next_run_at,
  last_run_at = excluded.last_run_at, last_status = excluded.last_status,
  last_error = excluded.last_error, last_session_id = excluded.last_session_id,
  revision = excluded.revision''',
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
      ],
    );
    return find(job.id)!;
  }

  void delete(String id) => _db.run('DELETE FROM cron_jobs WHERE id = ?', [id]);

  List<CronJob> due(DateTime now) => [
    for (final row in _db.select(
      "SELECT * FROM cron_jobs WHERE state = 'active' AND next_run_at <= ? "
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
  }) {
    final inserted = _db.run(
      '''
INSERT OR IGNORE INTO cron_runs
  (id, job_id, request_id, scheduled_for, is_manual, status, started_at)
VALUES (?, ?, ?, ?, ?, 'running', ?)''',
      [
        id,
        jobId,
        requestId,
        scheduledFor.epochSeconds,
        if (isManual) 1 else 0,
        now.epochSeconds,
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
  }) => _db.run(
    'UPDATE cron_runs SET status = ?, ended_at = ?, summary = ?, error = ? '
    'WHERE id = ?',
    [status, now.epochSeconds, summary, error, id],
  );

  List<CronRun> runs(String jobId, {int limit = 20}) => [
    for (final row in _db.select(
      'SELECT * FROM cron_runs WHERE job_id = ? '
      'ORDER BY scheduled_for DESC, started_at DESC LIMIT ?',
      [jobId, limit],
    ))
      cronRunFromRow(row),
  ];

  /// Runs that were going on when an earlier process ended.
  List<CronRun> get unfinishedRuns => [
    for (final row in _db.select(
      "SELECT * FROM cron_runs WHERE status = 'running' ORDER BY started_at",
    ))
      cronRunFromRow(row),
  ];

  int prune({required DateTime before}) => _db.run(
    "DELETE FROM cron_runs WHERE status <> 'running' AND scheduled_for < ?",
    [before.epochSeconds],
  );
}

/// Answers of the kind "always allow".
final class RuleStore {
  RuleStore(this._db);

  final StateDb _db;

  static ApprovalRule _fromRow(Map<String, Object?> row) => ApprovalRule(
    id: row['id']! as String,
    agentId: row['profile_name']! as String,
    toolName: row['tool_name']! as String,
    scope: row['scope']! as String,
    label: row['label']! as String,
    createdAt: dateTimeFromEpochSeconds(row['created_at']! as num),
    lastUsedAt: switch (row['last_used_at']) {
      final num at => dateTimeFromEpochSeconds(at),
      _ => null,
    },
  );

  List<ApprovalRule> all({String? agentId}) => [
    for (final row in _db.select(
      'SELECT * FROM approval_rules WHERE (? IS NULL OR profile_name = ?) '
      'ORDER BY created_at DESC',
      [agentId, agentId],
    ))
      _fromRow(row),
  ];

  /// Whether a rule covers the action. Remembers that it was used.
  bool allows({
    required String agentId,
    required String toolName,
    required String scope,
    required DateTime now,
  }) =>
      _db.run(
        'UPDATE approval_rules SET last_used_at = ? '
        'WHERE profile_name = ? AND tool_name = ? AND scope = ?',
        [now.epochSeconds, agentId, toolName, scope],
      ) >
      0;

  void add(ApprovalRule rule) => _db.run(
    'INSERT OR IGNORE INTO approval_rules '
    '(id, profile_name, tool_name, scope, label, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      rule.id,
      rule.agentId,
      rule.toolName,
      rule.scope,
      rule.label,
      rule.createdAt.epochSeconds,
    ],
  );

  void remove(String id) =>
      _db.run('DELETE FROM approval_rules WHERE id = ?', [id]);
}

final class UsageStore {
  UsageStore(this._db);

  final StateDb _db;

  void add({
    required String day,
    required String agentId,
    required ModelRef model,
    required String source,
    required LlmUsage usage,
    double? costUsd,
  }) => _db.run(
    '''
INSERT INTO usage_daily (day, profile_name, model, source, api_call_count,
  input_tokens, output_tokens, cache_read_tokens, cache_write_tokens,
  reasoning_tokens, estimated_cost_usd)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (day, profile_name, model, source) DO UPDATE SET
  api_call_count = api_call_count + excluded.api_call_count,
  input_tokens = input_tokens + excluded.input_tokens,
  output_tokens = output_tokens + excluded.output_tokens,
  cache_read_tokens = cache_read_tokens + excluded.cache_read_tokens,
  cache_write_tokens = cache_write_tokens + excluded.cache_write_tokens,
  reasoning_tokens = reasoning_tokens + excluded.reasoning_tokens,
  estimated_cost_usd =
    CASE WHEN excluded.estimated_cost_usd IS NULL THEN estimated_cost_usd
    ELSE COALESCE(estimated_cost_usd, 0) + excluded.estimated_cost_usd END''',
    [
      day,
      agentId,
      '$model',
      source,
      usage.calls,
      usage.input,
      usage.output,
      usage.cacheRead,
      usage.cacheWrite,
      usage.reasoning,
      costUsd,
    ],
  );

  List<UsageRow> daily({required String sinceDay, String? agentId}) => [
    for (final row in _db.select(
      'SELECT * FROM usage_daily WHERE day >= ? '
      'AND (? IS NULL OR profile_name = ?) '
      'ORDER BY day DESC, input_tokens + output_tokens DESC',
      [sinceDay, agentId, agentId],
    ))
      if (ModelRef.tryParse(row.str('model')) case final model?)
        UsageRow(
          day: row.str('day'),
          agentId: row.str('profile_name'),
          model: model,
          source: row.str('source'),
          usage: usageFromRow(row),
          costUsd: row.realOrNull('estimated_cost_usd'),
        ),
  ];
}

final class AttachmentStore {
  AttachmentStore(this._db, this._codec);

  final StateDb _db;
  final StoreCodec _codec;

  /// Hashes of all content that a message, a waiting prompt or an unsent
  /// delivery needs. Attachments of prompts that were never sent do not count.
  Set<String> get referencedHashes {
    final hash = RegExp(r'"sha256":"([0-9a-f]{64})"');
    return {
      for (final row in _db.select('''
SELECT media AS json FROM messages WHERE media IS NOT NULL
UNION ALL SELECT payload_json FROM session_admissions
  WHERE status IN ('queued', 'started', 'unknown')
UNION ALL SELECT message_json FROM deliveries
  WHERE status IN ('pending', 'sending', 'failed', 'unknown')
'''))
        for (final match in hash.allMatches(row.str('json'))) match[1]!,
    };
  }

  /// Forgets the attachments with this content. Returns how many there were.
  int forget(String sha256) =>
      _db.run('DELETE FROM attachments WHERE sha256 = ?', [sha256]);

  /// When content with this hash was last imported.
  DateTime? lastImportOf(String sha256) => _db
      .selectOne(
        'SELECT MAX(created_at) AS at FROM attachments WHERE sha256 = ?',
        [sha256],
      )
      ?.timeOrNull('at');

  void add(Attachment attachment, {required DateTime now}) => _db.run(
    'INSERT OR IGNORE INTO attachments '
    '(id, name, mime_type, path, sha256, bytes, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?)',
    [
      attachment.id,
      attachment.name,
      attachment.mimeType,
      _codec.encodePath(attachment.blob.path),
      attachment.blob.sha256,
      attachment.blob.bytes,
      now.epochSeconds,
    ],
  );

  Attachment? find(String id) {
    final row = _db.selectOne('SELECT * FROM attachments WHERE id = ?', [id]);
    return row == null
        ? null
        : Attachment(
            id: row.str('id'),
            name: row.str('name'),
            mimeType: row.str('mime_type'),
            blob: BlobRef(
              path: _codec.decodePath(row.str('path'))!,
              sha256: row.str('sha256'),
              bytes: row.integer('bytes'),
            ),
          );
  }
}
