import 'dart:convert';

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
    required this.by,
    required this.turnId,
    required this.isResume,
  });

  final Admission admission;
  final PromptSubmission prompt;

  /// Who sent the prompt, as it was when they did.
  final Principal by;
  final String turnId;

  /// True when an earlier process stored part of this turn. The turn goes on
  /// from what is stored instead of adding the user message again.
  final bool isResume;
}

/// Something the user said to a running turn that the model has not read yet.
@immutable
final class TurnNote {
  const TurnNote({
    required this.text,
    required this.by,
    required this.at,
    this.submissionId,
    this.prompt,
    this.about,
  });

  /// See [SteerReceipt.submissionId]. Null for notes nobody waits to see.
  final String? submissionId;
  final String text;
  final Principal by;
  final DateTime at;

  /// What the note becomes when the turn ends without reading it. Null for one
  /// that was nothing but a note, whose answer goes where that of the turn goes.
  final PromptSubmission? prompt;

  /// What the model reads before the text, which people do not see.
  final String? about;
}

/// A tool call that began.
@immutable
final class StartedCall {
  const StartedCall({
    required this.callId,
    required this.toolName,
    required this.hasEffects,
  });

  final String callId;
  final String toolName;
  final bool hasEffects;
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
      if (existing.str('payload_json') != payload) {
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
  admission_id, request_id, principal_id, principal_json, target_session_id,
  profile_name, payload_json, status, owner_epoch, priority, created_at
) VALUES (?, ?, ?, ?, ?, ?, ?, 'queued', ?, ?, ?)''',
      [
        id,
        prompt.submissionId,
        by.id,
        jsonEncode(principalToJson(by)),
        prompt.sessionId,
        agentId,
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

  /// Where the answer of the turn that runs in [sessionId] goes besides the
  /// session itself.
  DeliveryTarget? deliverNowIn(String sessionId) {
    final running = open(sessionId)
        .where((admission) => admission.status == AdmissionStatus.started)
        .firstOrNull;
    return running == null ? null : promptOf(running.id).deliver;
  }

  /// How many prompts whose id begins with [prefix] came into [sessionId] since
  /// anybody wrote there.
  int countSinceWritten(String sessionId, String prefix) => _db
      .selectOne(
        'SELECT COUNT(*) AS n FROM session_admissions '
        'WHERE target_session_id = ?1 AND substr(request_id, 1, ?3) = ?2 '
        'AND seq > COALESCE((SELECT MAX(seq) FROM session_admissions '
        'WHERE target_session_id = ?1 '
        "AND json_extract(payload_json, '\$.hidden') IS NULL), 0)",
        [sessionId, prefix, prefix.length],
      )!
      .integer('n');

  /// Everybody who wrote in [sessionId], the latest last, with the rights they
  /// had with their latest prompt.
  List<Principal> speakersOf(String sessionId) => [
    for (final row in _db.select(
      'SELECT principal_json, MAX(rowid) AS latest FROM session_admissions '
      'WHERE target_session_id = ? GROUP BY principal_id ORDER BY latest',
      [sessionId],
    ))
      principalFromJson(tryDecodeJsonObject(row.str('principal_json'))!),
  ];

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

  /// Who sent a prompt, with the rights they had then.
  Principal principalOf(String id) => principalFromJson(
    tryDecodeJsonObject(
      _db
          .selectOne(
            'SELECT principal_json FROM session_admissions '
            'WHERE admission_id = ?',
            [id],
          )!
          .str('principal_json'),
    )!,
  );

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

  /// How the latest finished prompt of a session ended.
  AdmissionOutcome? lastOutcomeOf(String sessionId) =>
      lastEndedIn(sessionId)?.outcome;

  Admission? lastEndedIn(String sessionId) {
    final row = _db.selectOne(
      'SELECT * FROM session_admissions WHERE target_session_id = ? '
      "AND status = 'terminal' ORDER BY finished_at DESC, seq DESC LIMIT 1",
      [sessionId],
    );
    return row == null ? null : admissionFromRow(row);
  }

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
        'turn_started_at = ?, failed_at = NULL WHERE id = ?',
        [now.epochSeconds, sessionId],
      )
      ..run(
        '''
UPDATE session_admissions SET status = 'started', owner_epoch = ?,
  generation = (SELECT runtime_generation FROM sessions WHERE id = ?),
  turn_id = ?, attempts = attempts + 1, suspended = 0, started_at = ?
WHERE admission_id = ?''',
        [epoch, sessionId, turn, now.epochSeconds, id],
      );
    return ClaimedPrompt(
      admission: find(id)!,
      prompt: promptOf(id),
      by: principalOf(id),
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
        'turn_started_at = CASE WHEN ? THEN NULL ELSE turn_started_at END, '
        'failed_at = CASE WHEN ? THEN ? ELSE failed_at END '
        'WHERE id = ?',
        [
          if (admission.status == AdmissionStatus.started) 1 else 0,
          if (outcome == AdmissionOutcome.failed) 1 else 0,
          now.epochSeconds,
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

  /// Sessions with prompts that wait or run.
  List<String> openSessions() => [
    for (final row in _db.select(
      'SELECT DISTINCT target_session_id AS id FROM session_admissions '
      "WHERE status IN ('queued', 'started')",
    ))
      row.str('id'),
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

  /// Puts a waiting prompt before the others of its session, with a priority of
  /// at least [atLeast]. Only the rest of a turn that was cut off, see [requeue],
  /// stays before it.
  Admission putFirst(String id, {required int atLeast}) => _db.transaction(() {
    _db.run(
      '''
UPDATE session_admissions SET priority = MAX(priority, ?, MIN(99, COALESCE((
  SELECT MAX(o.priority) + 1 FROM session_admissions o
  WHERE o.target_session_id = session_admissions.target_session_id
    AND o.admission_id != session_admissions.admission_id
    AND o.status = 'queued' AND o.priority < 100
), 0)))
WHERE status = 'queued' AND admission_id = ?''',
      [atLeast, id],
    );
    return require(id);
  });

  /// Puts an orphan or an undecided prompt back in front of the queue, to go on
  /// from what its turn has stored. [countsAsCrash] is false for a turn the
  /// system had put to sleep before it ended the process.
  Admission requeue(String id, {bool countsAsCrash = true}) => _db.transaction(
    () {
      final admission = require(id);
      _db
        ..run(
          "UPDATE session_admissions SET status = 'queued', generation = NULL, "
          'started_at = NULL, resumes = resumes + ?, priority = 100 '
          'WHERE admission_id = ?',
          [if (countsAsCrash) 1 else 0, id],
        )
        ..run('UPDATE sessions SET turn_started_at = NULL WHERE id = ?', [
          admission.sessionId,
        ]);
      return find(id)!;
    },
  );

  /// Remembers whether the system has put a running turn to sleep. A process
  /// that ends then has not crashed.
  void setSuspended(String id, {required bool suspended}) => _db.run(
    'UPDATE session_admissions SET suspended = ? WHERE admission_id = ?',
    [if (suspended) 1 else 0, id],
  );

  bool isSuspended(String id) => _db
      .selectOne(
        'SELECT suspended FROM session_admissions WHERE admission_id = ?',
        [id],
      )!
      .flag('suspended');

  /// Records that a tool is about to run.
  void markToolStarted(
    String id, {
    required String callId,
    required String toolName,
    required bool hasEffects,
    required DateTime now,
  }) => _db.run(
    'INSERT OR REPLACE INTO tool_starts '
    '(admission_id, call_id, tool_name, has_effects, started_at) '
    'VALUES (?, ?, ?, ?, ?)',
    [id, callId, toolName, if (hasEffects) 1 else 0, now.epochSeconds],
  );

  /// Forgets a call, in the transaction that stores its result.
  void markToolFinished(String id, String callId) => _db.run(
    'DELETE FROM tool_starts WHERE admission_id = ? AND call_id = ?',
    [id, callId],
  );

  /// Calls that began in the turn of [id] and have no stored result.
  List<StartedCall> unfinishedCalls(String id) => [
    for (final row in _db.select(
      'SELECT * FROM tool_starts WHERE admission_id = ? '
      'ORDER BY started_at, call_id',
      [id],
    ))
      StartedCall(
        callId: row.str('call_id'),
        toolName: row.str('tool_name'),
        hasEffects: row.flag('has_effects'),
      ),
  ];

  /// Notes for the turn of [id] that were not handed to the model yet.
  List<TurnNote> notesOf(String id) {
    final text = _db
        .selectOne(
          'SELECT notes FROM session_admissions WHERE admission_id = ?',
          [id],
        )
        ?.strOrNull('notes');
    return [
      if (text != null)
        for (final item in jsonDecode(text) as List<Object?>)
          if (asJsonMap(item) case final json?)
            TurnNote(
              text: json.requireStr('text'),
              by: principalFromJson(json.requireObject('by')),
              at: dateTimeFromEpochSeconds(json.number('at') ?? 0),
              submissionId: json.str('submission_id'),
              prompt: switch (json.object('prompt')) {
                final prompt? => _codec.submissionFromJson(
                  prompt,
                  sessionId: json.str('session_id') ?? '',
                  submissionId: json.str('submission_id') ?? '',
                ),
                null => null,
              },
              about: json.str('about'),
            ),
    ];
  }

  void addNote(String id, TurnNote note) =>
      _db.transaction(() => _writeNotes(id, [...notesOf(id), note]));

  void _writeNotes(String id, List<TurnNote> notes) => _db.run(
    'UPDATE session_admissions SET notes = ? WHERE admission_id = ?',
    [
      if (notes.isEmpty)
        null
      else
        jsonEncode([
          for (final note in notes)
            {
              'text': note.text,
              'by': principalToJson(note.by),
              'at': note.at.epochSeconds,
              'submission_id': ?note.submissionId,
              'about': ?note.about,
              if (note.prompt case final prompt?) ...{
                'session_id': prompt.sessionId,
                'prompt': _codec.submissionToJson(prompt),
              },
            },
        ]),
      id,
    ],
  );

  /// Returns the unread notes and forgets them. Store them elsewhere in the same
  /// transaction. With [onlyPrompts] those that have a [TurnNote.prompt].
  List<TurnNote> takeNotes(String id, {bool onlyPrompts = false}) =>
      _db.transaction(() {
        final notes = notesOf(id);
        bool isTaken(TurnNote note) => !onlyPrompts || note.prompt != null;
        if (notes.any(isTaken)) {
          _writeNotes(id, [
            for (final note in notes)
              if (!isTaken(note)) note,
          ]);
        }
        return [
          for (final note in notes)
            if (isTaken(note)) note,
        ];
      });

  /// Hands the waiting prompts of a session over to another one.
  int moveQueued(String fromSessionId, String toSessionId) => _db.run(
    'UPDATE session_admissions SET target_session_id = ? '
    "WHERE target_session_id = ? AND status = 'queued'",
    [toSessionId, fromSessionId],
  );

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

  /// Forgets finished prompts. They are only needed to recognise retries.
  int prune({required DateTime before}) => _db.run(
    "DELETE FROM session_admissions WHERE status = 'terminal' "
    'AND finished_at < ?',
    [before.epochSeconds],
  );
}
