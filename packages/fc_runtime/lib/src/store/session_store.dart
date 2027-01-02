import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import '../api/refusal.dart';
import '../api/session.dart';
import 'codec.dart';
import 'state_db.dart';

/// What a session keeps besides its public record: everything that must stay
/// the same between model calls so that provider prompt caches keep matching.
@immutable
final class SessionFrame {
  const SessionFrame({
    required this.options,
    this.system,
    this.toolNames,
    this.agentDigest,
    this.memoryDigest,
    this.todos = const [],
    this.queueHeld = false,
  });

  /// Settings given at creation: `max_turns`, `toolsets`, `skills`.
  final JsonMap options;

  /// Null until the first turn, and again after a compaction.
  final SystemPrompt? system;

  /// Names of the tools offered from the start, in order.
  final List<String>? toolNames;

  /// Digest of what the user had set for the agent when the prompt was frozen.
  final String? agentDigest;

  /// Digest of the memory the model of this session was last told about.
  final String? memoryDigest;
  final List<TodoItem> todos;
  final bool queueHeld;
}

/// The columns that end a conversation whose routing key goes to [next], which
/// was used later: only one of them can have it. The conversation stays readable
/// behind that one, as after a reset. [lastActivityAt] is in seconds.
Map<String, Object?> endedBehind(
  String next, {
  required double? lastActivityAt,
}) => {
  'ended_at': lastActivityAt,
  'end_reason': 'reset',
  'next_session_id': next,
};

final class SessionStore {
  SessionStore(this._db, this._codec);

  final StateDb _db;
  final StoreCodec _codec;

  /// Inserts a session, or returns the one created before by the same request.
  ({SessionRecord session, bool wasCreated}) create(
    NewSession session, {
    required String id,
    required String agentId,
    required String workspace,
    required String principalId,
    required DateTime now,
  }) => _db.transaction(() {
    final digest = _digest(session, agentId);
    final existing = _db.selectOne(
      'SELECT * FROM sessions WHERE created_by = ? AND create_request_id = ?',
      [principalId, session.requestId],
    );
    if (existing != null) {
      if (existing.str('create_digest') != digest) {
        throw const RuntimeRefusal(
          RefusalReason.admissionConflict,
          field: 'request_id',
          detail: 'This request id was used for a different session.',
        );
      }
      return (session: _codec.sessionFromRow(existing), wasCreated: false);
    }
    final parent = switch (session.parentId) {
      final parentId? => find(parentId),
      null => null,
    };
    _db.run(
      '''
INSERT INTO sessions (
  id, profile_name, source, session_key, chat_id, chat_type, thread_id,
  display_name, title, title_source, model, reasoning_effort, options, cwd,
  project_id, parent_session_id, root_session_id, started_at,
  last_activity_at, hidden, created_by, create_request_id, create_digest
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        id,
        agentId,
        session.source,
        session.key,
        session.chatId,
        session.chatType,
        session.threadId,
        session.contactName,
        session.title,
        session.title == null ? null : 'user',
        session.model?.toString(),
        session.effort?.name,
        jsonEncode(
          withoutNulls({
            'temporary': session.isTemporary ? true : null,
            'max_turns': session.maxTurns,
            'toolsets': session.toolsets,
            'skills': session.skills.isEmpty ? null : session.skills,
          }),
        ),
        _codec.encodePath(session.workspace ?? workspace),
        session.projectId,
        session.parentId,
        parent == null ? null : parent.rootId ?? parent.id,
        now.epochSeconds,
        now.epochSeconds,
        if (session.isHidden) 1 else 0,
        principalId,
        session.requestId,
        digest,
      ],
    );
    return (session: require(id), wasCreated: true);
  });

  /// The other conversations in the chat of [session], the last ones.
  Set<String> inSameChat(SessionRecord session) => {
    for (final row in _db.select(
      'SELECT id FROM sessions WHERE source = ? AND chat_id = ? '
      'AND thread_id IS ? AND id <> ? '
      'ORDER BY last_activity_at DESC LIMIT 50',
      [session.source, session.chatId, session.threadId, session.id],
    ))
      row.str('id'),
  };

  /// Every directory the sessions of [agentId] work in.
  Set<String> workspacesOf(String agentId) => {
    for (final row in _db.select(
      'SELECT DISTINCT cwd FROM sessions '
      'WHERE profile_name = ? AND cwd IS NOT NULL',
      [agentId],
    ))
      ?_codec.decodePath(row.strOrNull('cwd')),
  };

  static String _digest(NewSession session, String agentId) => canonicalJson(
    withoutNulls({
      'agent': agentId,
      'source': session.source,
      'key': session.key,
      'title': session.title,
      'model': session.model?.toString(),
      'effort': session.effort?.name,
      'workspace': session.workspace,
      'project': session.projectId,
      'parent': session.parentId,
      'max_turns': session.maxTurns,
      'toolsets': session.toolsets,
      'skills': session.skills.isEmpty ? null : session.skills,
      'hidden': session.isHidden ? true : null,
      'temporary': session.isTemporary ? true : null,
    }),
  );

  /// Whether this request created a session that still exists.
  bool wasCreated({required String principalId, required String requestId}) =>
      _db.selectOne(
        'SELECT 1 FROM sessions WHERE created_by = ? '
        'AND create_request_id = ?',
        [principalId, requestId],
      ) !=
      null;

  SessionRecord? find(String id) {
    final row = _db.selectOne('SELECT * FROM sessions WHERE id = ?', [id]);
    return row == null ? null : _codec.sessionFromRow(row);
  }

  SessionRecord require(String id) =>
      find(id) ??
      (throw RuntimeRefusal(
        RefusalReason.notFound,
        field: 'session_id',
        detail: 'No session "$id".',
      ));

  /// The live session of a routing key.
  SessionRecord? findByKey(String key) {
    final row = _db.selectOne(
      'SELECT * FROM sessions WHERE session_key = ? AND ended_at IS NULL',
      [key],
    );
    return row == null ? null : _codec.sessionFromRow(row);
  }

  /// Follows resets from [id] to the live session.
  String resolve(String id) => chainOf(id).last;

  /// [id] and, one after the other, the sessions that took its place by a
  /// reset. The last one is live. There is always an end, because a reset leads
  /// to a new session.
  Iterable<String> chainOf(String id) sync* {
    for (String? current = id; current != null;) {
      yield current;
      current = _db
          .selectOne('SELECT next_session_id FROM sessions WHERE id = ?', [
            current,
          ])
          ?.strOrNull('next_session_id');
    }
  }

  /// The sessions whose place [id] took, directly or one after the other.
  List<String> earlierIds(String id) => [
    for (final row in _db.select(
      '''
WITH RECURSIVE earlier(id, depth) AS (
  SELECT id, 1 FROM sessions WHERE next_session_id = ?
  UNION
  SELECT s.id, depth + 1 FROM sessions s JOIN earlier e
    ON s.next_session_id = e.id
)
SELECT id FROM earlier ORDER BY depth''',
      [id],
    ))
      row.str('id'),
  ];

  /// Sets columns and, unless [bump] is false, increases the revision.
  /// [rewritesHistory] starts a new generation, which makes older controls
  /// stale.
  SessionRecord update(
    String id,
    Map<String, Object?> columns, {
    bool bump = true,
    bool rewritesHistory = false,
  }) {
    final sets = [
      for (final column in columns.keys) '$column = ?',
      if (bump) 'runtime_revision = runtime_revision + 1',
      if (rewritesHistory) 'runtime_generation = runtime_generation + 1',
    ];
    if (sets.isNotEmpty) {
      _db.run('UPDATE sessions SET ${sets.join(', ')} WHERE id = ?', [
        ...columns.values,
        id,
      ]);
    }
    return require(id);
  }

  /// What `marked_unread` holds when an answer did not reach its messenger. 1 is
  /// a mark that somebody has set.
  static const int _notDelivered = 2;

  /// Marks a session as unread because an answer did not reach its messenger.
  /// False when it was marked already.
  bool markNotDelivered(String id) =>
      _db.run(
        'UPDATE sessions SET marked_unread = $_notDelivered, '
        'runtime_revision = runtime_revision + 1 '
        'WHERE id = ? AND marked_unread = 0',
        [id],
      ) >
      0;

  /// Takes the mark of [markNotDelivered] away, unless another answer has
  /// failed since somebody read the chat. A mark that somebody has set stays.
  /// False when there was none.
  bool clearNotDelivered(String id) =>
      _db.run(
        'UPDATE sessions SET marked_unread = 0, '
        'runtime_revision = runtime_revision + 1 '
        'WHERE id = ? AND marked_unread = $_notDelivered AND NOT EXISTS ('
        'SELECT 1 FROM deliveries d WHERE d.session_id = sessions.id '
        "AND d.status IN ('failed', 'unknown') "
        'AND d.updated_at > COALESCE(sessions.last_read_at, 0))',
        [id],
      ) >
      0;

  /// Changes the working directory of file tools.
  SessionRecord setWorkspace(String id, String path) =>
      update(id, {'cwd': _codec.encodePath(path)});

  SessionFrame frame(String id) {
    final row = _db.selectOne(
      '''
SELECT s.options, s.tool_names, s.agent_digest, s.memory_digest, s.todos,
  s.queue_held, p.stable, p.context
FROM sessions s LEFT JOIN system_prompts p ON p.hash = s.system_prompt_hash
WHERE s.id = ?''',
      [id],
    );
    if (row == null) require(id);
    final names = row!.strOrNull('tool_names');
    final stable = row.strOrNull('stable');
    return SessionFrame(
      options: tryDecodeJsonObject(row.str('options')) ?? const {},
      system: stable == null
          ? null
          : SystemPrompt(stable: stable, context: row.str('context')),
      toolNames: names == null ? null : stringsFromJson(names),
      agentDigest: row.strOrNull('agent_digest'),
      memoryDigest: row.strOrNull('memory_digest'),
      todos: _todosFrom(row.strOrNull('todos')),
      queueHeld: row.flag('queue_held'),
    );
  }

  /// Freezes the system prompt and the tools of a session.
  void freeze(
    String id, {
    required SystemPrompt system,
    required List<String> toolNames,
    required String hash,
    String? agentDigest,
    String? memoryDigest,
  }) => _db.transaction(() {
    _db
      ..run(
        'INSERT OR IGNORE INTO system_prompts (hash, stable, context) '
        'VALUES (?, ?, ?)',
        [hash, system.stable, system.context],
      )
      ..run(
        'UPDATE sessions SET system_prompt_hash = ?, tool_names = ?, '
        'agent_digest = ?, memory_digest = ? WHERE id = ?',
        [hash, jsonEncode(toolNames), agentDigest, memoryDigest, id],
      );
  });

  /// Deletes the frozen prompts that no session uses any more. Returns how many
  /// there were.
  int prunePrompts() => _db.run(
    'DELETE FROM system_prompts WHERE hash NOT IN ('
    'SELECT system_prompt_hash FROM sessions '
    'WHERE system_prompt_hash IS NOT NULL)',
  );

  /// Makes the next model call build the system prompt and tool list again.
  void unfreeze(String id) => _db.run(
    'UPDATE sessions SET system_prompt_hash = NULL, tool_names = NULL, '
    'agent_digest = NULL, memory_digest = NULL WHERE id = ?',
    [id],
  );

  /// Remembers which memory the model of a session knows by now.
  void setMemoryDigest(String id, String digest) => _db.run(
    'UPDATE sessions SET memory_digest = ? WHERE id = ?',
    [digest, id],
  );

  void saveTodos(String id, List<TodoItem> todos) =>
      _db.run('UPDATE sessions SET todos = ? WHERE id = ?', [
        todos.isEmpty
            ? null
            : jsonEncode([
                for (final item in todos)
                  {'id': item.id, 'content': item.text, 'status': item.status},
              ]),
        id,
      ]);

  static List<TodoItem> _todosFrom(String? text) => text == null
      ? const []
      : [
          for (final item in jsonDecode(text) as List<Object?>)
            if (asJsonMap(item) case final json?)
              TodoItem(
                id: json.str('id') ?? '',
                text: json.str('content') ?? '',
                status: json.str('status') ?? 'pending',
              ),
        ];

  /// Adds the tokens of a model call to the totals of a session.
  void addUsage(
    String id,
    LlmUsage usage, {
    required int contextTokens,
    double? costUsd,
  }) => _db.run(
    '''
UPDATE sessions SET
  api_call_count = api_call_count + ?,
  input_tokens = input_tokens + ?,
  output_tokens = output_tokens + ?,
  cache_read_tokens = cache_read_tokens + ?,
  cache_write_tokens = cache_write_tokens + ?,
  reasoning_tokens = reasoning_tokens + ?,
  context_tokens = ?,
  estimated_cost_usd =
    CASE WHEN ? IS NULL THEN estimated_cost_usd
    ELSE COALESCE(estimated_cost_usd, 0) + ? END
WHERE id = ?''',
    [
      usage.calls,
      usage.input,
      usage.output,
      usage.cacheRead,
      usage.cacheWrite,
      usage.reasoning,
      contextTokens,
      costUsd,
      costUsd,
      id,
    ],
  );

  /// Sessions with prompts that are queued, running or undecided.
  List<SessionRecord> withOpenAdmissions() => [
    for (final row in _db.select('''
SELECT * FROM sessions WHERE id IN (
  SELECT target_session_id FROM session_admissions
  WHERE status IN ('queued', 'started', 'unknown')
) ORDER BY last_activity_at DESC'''))
      _codec.sessionFromRow(row),
  ];

  List<SessionRecord> childrenOf(String id) => [
    for (final row in _db.select(
      'SELECT * FROM sessions WHERE parent_session_id = ? ORDER BY row',
      [id],
    ))
      _codec.sessionFromRow(row),
  ];

  /// Ends [id] and starts an empty session under the same routing key.
  SessionRecord reset(
    String id, {
    required String newId,
    required DateTime now,
  }) => _db.transaction(() {
    require(id);
    // The old session lets go of the key first: only one may hold it.
    update(id, {
      'ended_at': now.epochSeconds,
      'end_reason': 'reset',
      'next_session_id': newId,
      'queue_held': 0,
    });
    _db.run(
      '''
INSERT INTO sessions (
  id, profile_name, source, session_key, chat_id, chat_type, thread_id,
  display_name, model, reasoning_effort, options, cwd, project_id,
  started_at, last_activity_at, pinned, hidden, runtime_generation,
  created_by, create_request_id, create_digest
)
SELECT ?, profile_name, source, session_key, chat_id, chat_type, thread_id,
  display_name, model, reasoning_effort, options, cwd, project_id,
  ?, ?, pinned, hidden, 0, 'system', 'reset:' || ?, ''
FROM sessions WHERE id = ?''',
      [newId, now.epochSeconds, now.epochSeconds, newId, id],
    );
    return require(newId);
  });

  /// Files the conversations at [from] under [to], also those that ended and
  /// copies, which have no key. What was frozen for them was for other eyes.
  void moveChat(ChatRoute from, ChatRoute to) => _db.run(
    '''
UPDATE sessions SET chat_type = ?, chat_id = ?, thread_id = ?,
  session_key = CASE WHEN session_key IS NOT NULL THEN ? END,
  system_prompt_hash = NULL, tool_names = NULL, agent_digest = NULL,
  memory_digest = NULL, runtime_revision = runtime_revision + 1
WHERE session_key = ? OR session_key IS NULL AND profile_name = ?
  AND source = ? AND chat_type = ? AND chat_id = ? AND thread_id IS ?''',
    [
      to.type,
      to.chatId,
      to.threadId,
      to.key,
      from.key,
      from.agentId,
      from.channel,
      from.type,
      from.chatId,
      from.threadId,
    ],
  );

  /// Creates a session with the settings of [id] and none of its messages.
  ///
  /// A branch of a subagent or of a routine is a chat of the user: it does not
  /// go away with a parent, and nobody else writes in it.
  SessionRecord fork(
    String id, {
    required String newId,
    required DateTime now,
    String? title,
  }) => _db.transaction(() {
    final parent = require(id);
    _db.run(
      '''
INSERT INTO sessions (
  id, profile_name, source, title, title_source, model, reasoning_effort,
  options, system_prompt_hash, tool_names, agent_digest, memory_digest, cwd,
  project_id, parent_session_id, root_session_id, started_at,
  last_activity_at, created_by, create_request_id, create_digest
)
SELECT ?, profile_name, CASE WHEN source IN (?, ?) THEN ? ELSE source END,
  ?, 'user', model, reasoning_effort, options,
  system_prompt_hash, tool_names, agent_digest, memory_digest, cwd,
  project_id, id,
  COALESCE(root_session_id, id), ?, ?, 'system', 'branch:' || ?, ''
FROM sessions WHERE id = ?''',
      [
        newId,
        SessionSource.subagent,
        SessionSource.cron,
        SessionSource.app,
        title ?? parent.title,
        now.epochSeconds,
        now.epochSeconds,
        newId,
        id,
      ],
    );
    return require(newId);
  });

  /// Deletes what an earlier process has left of temporary sessions.
  void deleteTemporary() {
    // No JSON function, which would refuse all of them for a damaged one.
    final rows = _db.select(
      "SELECT id FROM sessions WHERE options LIKE '%\"temporary\":true%'",
    );
    for (final row in rows) {
      delete(row.str('id'));
    }
  }

  /// Deletes a session with its messages, and the subagent sessions below it.
  /// Returns every id that is gone.
  List<String> delete(String id) => _db.transaction(() {
    final ids = <String>[id];
    for (var i = 0; i < ids.length; i++) {
      ids.addAll([
        for (final child in childrenOf(ids[i]))
          if (child.source == SessionSource.subagent) child.id,
      ]);
    }
    for (final gone in ids.reversed) {
      _db
        // Messages go first, one table at a time, so that the search triggers
        // still find their text.
        ..run('DELETE FROM messages WHERE session_id = ?', [gone])
        ..run('DELETE FROM sessions WHERE id = ?', [gone])
        ..run(
          'UPDATE sessions SET parent_session_id = NULL '
          'WHERE parent_session_id = ?',
          [gone],
        )
        ..run(
          'UPDATE sessions SET next_session_id = NULL '
          'WHERE next_session_id = ?',
          [gone],
        );
    }
    return ids;
  });
}
