import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import 'codec.dart';
import 'state_db.dart';

/// A prompt whose turn was just claimed.
@immutable
final class ClaimedPrompt {
  const ClaimedPrompt({
    required this.admission,
    required this.prompt,
    required this.turnId,
    required this.isResume,
  });

  final Admission admission;
  final PromptSubmission prompt;
  final String turnId;

  /// True when an earlier process stored part of this turn. The turn goes on
  /// from what is stored instead of adding the user message again.
  final bool isResume;
}

/// The queue of prompts. An admission moves from `queued` to `started` to
/// `terminal`; `unknown` is where a started one goes when the process died and a
/// tool may have had effects.
final class AdmissionStore {
  AdmissionStore(this._db, this._codec);

  final StateDb _db;
  final StoreCodec _codec;

  /// Stores a prompt. The same submission by the same principal returns the
  /// stored admission; other content under a used id is refused.
  Admission admit(
    PromptSubmission prompt, {
    required String id,
    required String agentId,
    required Principal by,
    required int epoch,
    required DateTime now,
    int priority = 0,
  }) => _db.transaction(() {
    final payload = canonicalJson(_codec.submissionToJson(prompt));
    final existing = _db.selectOne(
      'SELECT * FROM session_admissions WHERE principal_id = ? '
      'AND target_session_id = ? AND request_id = ?',
      [by.id, prompt.sessionId, prompt.submissionId],
    );
    if (existing != null) {
      if (existing.str('payload_digest') != payload) {
        throw const RuntimeRefusal(
          RefusalReason.admissionConflict,
          field: 'submission_id',
          detail: 'This submission id was used for a different prompt.',
        );
      }
      return admissionFromRow(existing, wasDuplicate: true);
    }
    _db.insert(
      '''
INSERT INTO session_admissions (
  admission_id, request_id, principal_id, target_session_id, profile_name,
  payload_json, payload_digest, status, owner_epoch, priority, created_at
) VALUES (?, ?, ?, ?, ?, ?, ?, 'queued', ?, ?, ?)''',
      [
        id,
        prompt.submissionId,
        by.id,
        prompt.sessionId,
        agentId,
        payload,
        payload,
        epoch,
        priority,
        now.epochSeconds,
      ],
    );
    return find(id)!;
  });

  Admission? find(String id) {
    final row = _db.selectOne(
      'SELECT * FROM session_admissions WHERE admission_id = ?',
      [id],
    );
    return row == null ? null : admissionFromRow(row);
  }

  Admission require(String id) =>
      find(id) ??
      (throw RuntimeRefusal(
        RefusalReason.unknownExecution,
        field: 'admission_id',
        detail: 'No admission "$id".',
      ));

  Admission? findSubmission({
    required String sessionId,
    required String submissionId,
    required String principalId,
  }) {
    final row = _db.selectOne(
      'SELECT * FROM session_admissions WHERE principal_id = ? '
      'AND target_session_id = ? AND request_id = ?',
      [principalId, sessionId, submissionId],
    );
    return row == null ? null : admissionFromRow(row);
  }

  PromptSubmission promptOf(String id) {
    final row = _db.selectOne(
      'SELECT payload_json, target_session_id, request_id '
      'FROM session_admissions WHERE admission_id = ?',
      [id],
    )!;
    return _codec.submissionFromJson(
      tryDecodeJsonObject(row.str('payload_json'))!,
      sessionId: row.str('target_session_id'),
      submissionId: row.str('request_id'),
    );
  }

  /// Queued, running and undecided prompts of a session, in running order.
  List<Admission> open(String sessionId) => [
    for (final row in _db.select(
      '''
SELECT * FROM session_admissions
WHERE target_session_id = ? AND status IN ('queued', 'started', 'unknown')
ORDER BY status = 'started' DESC, priority DESC, seq''',
      [sessionId],
    ))
      admissionFromRow(row),
  ];

  /// Sessions with something to run now, in the order in which they should get
  /// a turn.
  List<String> runnableSessions() => [
    for (final row in _db.select('''
SELECT a.target_session_id AS id, MAX(a.priority) AS top, MIN(a.seq) AS first
FROM session_admissions a JOIN sessions s ON s.id = a.target_session_id
WHERE a.status = 'queued' AND s.queue_held = 0
GROUP BY a.target_session_id
HAVING NOT EXISTS (
  SELECT 1 FROM session_admissions b
  WHERE b.target_session_id = a.target_session_id AND b.status = 'started'
)
ORDER BY top DESC, first'''))
      row.str('id'),
  ];

  /// Starts the next prompt of a session: marks it, gives the session a new
  /// generation and records when the turn began. Null when there is nothing to
  /// start, the queue is held or a turn runs already.
  ClaimedPrompt? claimNext(
    String sessionId, {
    required int epoch,
    required String turnId,
    required DateTime now,
  }) => _db.transaction(() {
    final row = _db.selectOne(
      '''
SELECT a.* FROM session_admissions a
JOIN sessions s ON s.id = a.target_session_id
WHERE a.target_session_id = ? AND a.status = 'queued' AND s.queue_held = 0
  AND NOT EXISTS (
    SELECT 1 FROM session_admissions b
    WHERE b.target_session_id = a.target_session_id AND b.status = 'started'
  )
ORDER BY a.priority DESC, a.seq LIMIT 1''',
      [sessionId],
    );
    if (row == null) return null;
    final id = row.str('admission_id');
    // A turn that continues keeps its id, so that its rows stay together.
    final previousTurn = row.strOrNull('turn_id');
    final turn = previousTurn ?? turnId;
    _db
      ..run(
        'UPDATE sessions SET runtime_generation = runtime_generation + 1, '
        'turn_started_at = ? WHERE id = ?',
        [now.epochSeconds, sessionId],
      )
      ..run(
        '''
UPDATE session_admissions SET status = 'started', owner_epoch = ?,
  generation = (SELECT runtime_generation FROM sessions WHERE id = ?),
  turn_id = ?, attempts = attempts + 1, started_at = ?
WHERE admission_id = ?''',
        [epoch, sessionId, turn, now.epochSeconds, id],
      );
    return ClaimedPrompt(
      admission: find(id)!,
      prompt: promptOf(id),
      turnId: turn,
      isResume: previousTurn != null,
    );
  });

  /// Ends a prompt and, if it was running, the turn of its session.
  Admission settle(
    String id,
    AdmissionOutcome outcome, {
    required DateTime now,
  }) => _db.transaction(() {
    final admission = require(id);
    if (admission.status == AdmissionStatus.terminal) return admission;
    _db
      ..run(
        "UPDATE session_admissions SET status = 'terminal', outcome = ?, "
        'finished_at = ? WHERE admission_id = ?',
        [outcome.name, now.epochSeconds, id],
      )
      ..run(
        'UPDATE sessions SET runtime_revision = runtime_revision + 1, '
        'turn_started_at = CASE WHEN ? THEN NULL ELSE turn_started_at END '
        'WHERE id = ?',
        [
          if (admission.status == AdmissionStatus.started) 1 else 0,
          admission.sessionId,
        ],
      );
    return find(id)!;
  });

  /// Prompts that an earlier process was running when it ended.
  List<Admission> orphans({required int epoch}) => [
    for (final row in _db.select(
      "SELECT * FROM session_admissions WHERE status = 'started' "
      'AND owner_epoch < ? ORDER BY seq',
      [epoch],
    ))
      admissionFromRow(row),
  ];

  /// How often an earlier process already continued this prompt.
  int resumesOf(String id) => _db
      .selectOne(
        'SELECT resumes FROM session_admissions WHERE admission_id = ?',
        [id],
      )!
      .integer('resumes');

  String? turnIdOf(String id) => _db
      .selectOne(
        'SELECT turn_id FROM session_admissions WHERE admission_id = ?',
        [id],
      )
      ?.strOrNull('turn_id');

  /// Puts an orphan or an undecided prompt back in front of the queue, to go on
  /// from what its turn has stored.
  Admission requeue(String id) => _db.transaction(() {
    final admission = require(id);
    _db
      ..run(
        "UPDATE session_admissions SET status = 'queued', generation = NULL, "
        'started_at = NULL, resumes = resumes + 1, priority = 100 '
        'WHERE admission_id = ?',
        [id],
      )
      ..run('UPDATE sessions SET turn_started_at = NULL WHERE id = ?', [
        admission.sessionId,
      ]);
    return find(id)!;
  });

  /// Leaves the decision about an orphan to the user.
  Admission markUnknown(String id) => _db.transaction(() {
    final admission = require(id);
    _db
      ..run(
        "UPDATE session_admissions SET status = 'unknown' "
        'WHERE admission_id = ?',
        [id],
      )
      ..run('UPDATE sessions SET turn_started_at = NULL WHERE id = ?', [
        admission.sessionId,
      ]);
    return find(id)!;
  });

  /// Lets a queued prompt go before the others.
  void prioritize(String id, int priority) => _db.run(
    'UPDATE session_admissions SET priority = ? '
    "WHERE admission_id = ? AND status = 'queued'",
    [priority, id],
  );

  /// Forgets finished prompts. They are only needed to recognise retries.
  int prune({required DateTime before}) => _db.run(
    "DELETE FROM session_admissions WHERE status = 'terminal' "
    'AND finished_at < ?',
    [before.epochSeconds],
  );
}
