import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/session.dart';
import 'codec.dart';
import 'session_store.dart';
import 'state_db.dart';
import 'stored_replay.dart';

/// What happened to the outside world when a tool call ended.
enum ToolEffect {
  executed('executed'),
  notExecuted('not_executed'),

  /// The call was running when the turn or the process ended.
  unknown('unknown');

  const ToolEffect(this.column);

  final String column;
}

/// A message to store.
@immutable
final class MessageDraft {
  const MessageDraft({
    required this.role,
    required this.at,
    this.text = '',
    this.apiText,
    this.media = const [],
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.isError = false,
    this.effect,
    this.reasoning,
    this.replay,
    this.finish,
    this.model,
    this.usage,
    this.displayKind,
    this.displayText,
    this.displayData = const {},
    this.submissionId,
    this.externalId,
    this.authorName,
    this.turnId,
  });

  final String role;
  final DateTime at;

  /// Clean text, for people.
  final String text;

  /// Text for the model, when it differs: with per-turn context, or shortened.
  /// It is stored, so that replaying the history gives identical bytes.
  final String? apiText;
  final List<MediaPart> media;
  final List<ToolCallPart> toolCalls;
  final String? toolCallId;
  final String? toolName;
  final bool isError;
  final ToolEffect? effect;
  final String? reasoning;
  final StoredReplay? replay;
  final String? finish;
  final ModelRef? model;
  final LlmUsage? usage;
  final String? displayKind;
  final String? displayText;
  final JsonMap displayData;
  final String? submissionId;
  final String? externalId;
  final String? authorName;
  final String? turnId;
}

/// A stored message with what only the model needs.
@immutable
final class HistoryRow {
  const HistoryRow({
    required this.message,
    this.apiText,
    this.replay,
    this.effect,
    this.turnId,
    this.authorName,
    this.sendsMedia = true,
  });

  final MessageRecord message;
  final String? apiText;
  final StoredReplay? replay;
  final String? effect;
  final String? turnId;
  final String? authorName;

  /// Whether the model still gets the media, or only the text.
  final bool sendsMedia;

  /// Text for the model.
  String get modelText => apiText ?? message.text;
}

final class MessageStore {
  MessageStore(this._db, this._codec);

  static const String _order = 'COALESCE(position, id)';

  final StateDb _db;
  final StoreCodec _codec;

  /// What [history] read last. It is not kept from the garbage collector: a
  /// long conversation takes megabytes.
  ({String sessionId, int revision, WeakReference<List<HistoryRow>> rows})?
  _lastHistory;

  /// Stores a message and brings the counters of its session up to date.
  /// Returns the row id.
  int append(String sessionId, MessageDraft draft) => _db.transaction(() {
    final id = _insert(sessionId, draft);
    final isVisible = draft.displayKind != 'hidden' && draft.role != 'system';
    final isChat = draft.role == 'user' || draft.role == 'assistant';
    final preview = isVisible && isChat ? _preview(draft) : '';
    _db.run(
      '''
UPDATE sessions SET
  message_count = message_count + ?,
  tool_call_count = tool_call_count + ?,
  last_activity_at = MAX(last_activity_at, ?),
  last_reply_at = CASE WHEN ? THEN ? ELSE last_reply_at END,
  preview = CASE WHEN ? = '' THEN preview ELSE ? END
WHERE id = ?''',
      [
        if (isVisible && isChat) 1 else 0,
        draft.toolCalls.length,
        draft.at.epochSeconds,
        if (isVisible && draft.role == 'assistant' && draft.text.isNotEmpty)
          1
        else
          0,
        draft.at.epochSeconds,
        preview,
        preview,
        sessionId,
      ],
    );
    return id;
  });

  int _insert(String sessionId, MessageDraft draft, {double? position}) =>
      _db.insert(
        '''
INSERT INTO messages (
  session_id, role, content, api_content, media, tool_calls, tool_call_id,
  tool_name, is_error, effect_disposition, reasoning, replay, finish_reason,
  model, usage, timestamp, position, display_kind, display_text,
  display_metadata, submission_id, platform_message_id, author_name, turn_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
        [
          sessionId,
          draft.role,
          draft.text,
          draft.apiText,
          _codec.encodeMedia(draft.media),
          encodeToolCalls(draft.toolCalls),
          draft.toolCallId,
          draft.toolName,
          if (draft.isError) 1 else 0,
          draft.effect?.column,
          draft.reasoning,
          draft.replay?.encode(),
          draft.finish,
          draft.model?.toString(),
          switch (draft.usage) {
            final usage? => jsonEncode(usage.toJson()),
            null => null,
          },
          draft.at.epochSeconds,
          position,
          draft.displayKind,
          draft.displayText,
          if (draft.displayData.isEmpty)
            null
          else
            jsonEncode(draft.displayData),
          draft.submissionId,
          draft.externalId,
          draft.authorName,
          draft.turnId,
        ],
      );

  static String _preview(MessageDraft draft) {
    final text = (draft.displayText ?? draft.text)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Cut between characters, not inside a surrogate pair.
    final runes = text.runes;
    return runes.length <= 160
        ? text
        : '${String.fromCharCodes(runes.take(159))}…';
  }

  MessageRecord? find(String sessionId, int id) {
    final row = _db.selectOne(
      'SELECT * FROM messages WHERE id = ? AND session_id = ?',
      [id, sessionId],
    );
    return row == null ? null : _codec.messageFromRow(row);
  }

  /// The message a channel knows as [externalId].
  MessageRecord? findExternal(String sessionId, String externalId) {
    final row = _db.selectOne(
      'SELECT * FROM messages '
      'WHERE session_id = ? AND platform_message_id = ? LIMIT 1',
      [sessionId, externalId],
    );
    return row == null ? null : _codec.messageFromRow(row);
  }

  MessagePage page(String sessionId, MessageQuery query) {
    final visible = [
      'session_id = ?',
      if (!query.includeInactive)
        query.includeCompacted ? '(active = 1 OR compacted = 1)' : 'active = 1',
    ].join(' AND ');
    final total = _db
        .selectOne('SELECT count(*) AS n FROM messages WHERE $visible', [
          sessionId,
        ])!
        .integer('n');
    final backwards = query.afterId == null && query.newestFirstPage;
    final bounds = [
      if (query.beforeId != null)
        ' AND $_order < (SELECT $_order FROM messages WHERE id = ?)',
      if (query.afterId != null)
        ' AND $_order > (SELECT $_order FROM messages WHERE id = ?)',
    ].join();
    final rows = _db.select(
      'SELECT * FROM messages WHERE $visible$bounds '
      'ORDER BY $_order ${backwards ? 'DESC' : 'ASC'} LIMIT ? OFFSET ?',
      [
        sessionId,
        ?query.beforeId,
        ?query.afterId,
        query.limit + 1,
        query.offset,
      ],
    );
    final page = [
      for (final row in rows.take(query.limit)) _codec.messageFromRow(row),
    ];
    return MessagePage(
      messages: backwards ? page.reversed.toList() : page,
      total: total,
      hasMore: rows.length > query.limit,
    );
  }

  /// The messages the model still sees, oldest first.
  ///
  /// Before every request it is asked for twice, to measure and to send. The
  /// second time costs nothing, unless something was stored in between.
  List<HistoryRow> history(String sessionId) {
    if (_lastHistory case final last?
        when last.sessionId == sessionId && last.revision == _db.revision) {
      if (last.rows.target case final rows?) return rows;
    }
    final rows = List<HistoryRow>.unmodifiable([
      for (final row in _db.select(
        'SELECT * FROM messages WHERE session_id = ? AND active = 1 '
        'ORDER BY $_order',
        [sessionId],
      ))
        _historyRow(row),
    ]);
    _lastHistory = (
      sessionId: sessionId,
      revision: _db.revision,
      rows: WeakReference(rows),
    );
    return rows;
  }

  /// Every row a turn stored, oldest first.
  List<HistoryRow> ofTurn(String sessionId, String turnId) => [
    for (final row in _db.select(
      'SELECT * FROM messages WHERE session_id = ? AND turn_id = ? '
      'ORDER BY $_order',
      [sessionId, turnId],
    ))
      _historyRow(row),
  ];

  HistoryRow _historyRow(Row row) => HistoryRow(
    message: _codec.messageFromRow(row),
    apiText: row.strOrNull('api_content'),
    replay: StoredReplay.decode(row.strOrNull('replay')),
    effect: row.strOrNull('effect_disposition'),
    turnId: row.strOrNull('turn_id'),
    authorName: row.strOrNull('author_name'),
    sendsMedia: row.flag('api_media'),
  );

  /// Takes the messages from [messageId] on out of the conversation. They stay
  /// in the database. Returns how many they were.
  int rewind(String sessionId, int messageId) => _db.transaction(() {
    final removed = _db.run(
      'UPDATE messages SET active = 0, compacted = 0 '
      'WHERE session_id = ? AND (active = 1 OR compacted = 1) '
      'AND $_order >= (SELECT $_order FROM messages WHERE id = ?)',
      [sessionId, messageId],
    );
    _reviveWithoutSummary(sessionId);
    _recount(sessionId);
    return removed;
  });

  /// Brings back what the model saw before a summary that is no longer part of
  /// the conversation: the summary before it with the messages that followed, or
  /// everything if there was none. Does nothing while a summary is active.
  void _reviveWithoutSummary(String sessionId) {
    final latest = _db.selectOne(
      'SELECT active, $_order AS o FROM messages WHERE session_id = ? '
      "AND display_kind = 'compaction' AND (active = 1 OR compacted = 1) "
      'ORDER BY $_order DESC LIMIT 1',
      [sessionId],
    );
    if (latest != null && latest.flag('active')) return;
    _db.run(
      'UPDATE messages SET active = 1, compacted = 0 '
      'WHERE session_id = ? AND compacted = 1 AND $_order >= ?',
      [sessionId, latest?.realOrNull('o') ?? 0],
    );
  }

  /// Replaces the active messages before [firstKeptId] by [summary]. The
  /// originals stay readable. Returns the row id of the summary.
  int compact(
    String sessionId, {
    required int firstKeptId,
    required MessageDraft summary,
  }) => _db.transaction(() {
    final position = _db
        .selectOne('SELECT $_order AS o FROM messages WHERE id = ?', [
          firstKeptId,
        ])!
        .realOrNull('o')!;
    _db.run(
      'UPDATE messages SET active = 0, compacted = 1 '
      'WHERE session_id = ? AND active = 1 AND $_order < ?',
      [sessionId, position],
    );
    return _insert(sessionId, summary, position: position - 0.5);
  });

  /// Copies the visible conversation, up to and including [throughId], into
  /// another session. Returns how many messages were copied.
  int copy(String fromSessionId, String toSessionId, {int? throughId}) =>
      _db.transaction(() {
        final copied = _db.run(
          '''
INSERT INTO messages (
  session_id, role, content, api_content, api_media, media, tool_calls,
  tool_call_id, tool_name, is_error, effect_disposition, reasoning, replay,
  finish_reason, model, usage, timestamp, position, active, compacted,
  display_kind, display_text, display_metadata, submission_id,
  platform_message_id, author_name, turn_id
)
SELECT ?, role, content, api_content, api_media, media, tool_calls, tool_call_id,
  tool_name, is_error, effect_disposition, reasoning, replay, finish_reason,
  model, usage, timestamp, NULL, active, compacted, display_kind,
  display_text, display_metadata, submission_id, platform_message_id,
  author_name, turn_id
FROM messages
WHERE session_id = ? AND (active = 1 OR compacted = 1)
  AND (? IS NULL
    OR $_order <= (SELECT $_order FROM messages WHERE id = ?))
ORDER BY $_order''',
          [toSessionId, fromSessionId, throughId, throughId],
        );
        _reviveWithoutSummary(toSessionId);
        _recount(toSessionId);
        return copied;
      });

  /// Shows a hidden message, with [text] for people and [apiText] for the model.
  /// Used when a reply that was sent in pieces ends with the piece [id].
  void reveal(
    int id, {
    required String text,
    required String apiText,
    String? finish,
  }) => _db.transaction(() {
    _db.run(
      'UPDATE messages SET content = ?, api_content = ?, display_kind = NULL, '
      'finish_reason = COALESCE(?, finish_reason) WHERE id = ?',
      [text, apiText, finish, id],
    );
    final row = _db.selectOne('SELECT session_id FROM messages WHERE id = ?', [
      id,
    ]);
    if (row != null) _recount(row.str('session_id'));
  });

  /// Stops sending the media of a message to the model.
  void omitMedia(int id) =>
      _db.run('UPDATE messages SET api_media = 0 WHERE id = ?', [id]);

  /// Changes what the model reads for a message, without touching what people
  /// see. Used to shorten old tool results.
  void setModelText(int id, String text) =>
      _db.run('UPDATE messages SET api_content = ? WHERE id = ?', [text, id]);

  /// Stops sending the state of its provider with an answer.
  void forgetReplay(int id) =>
      _db.run('UPDATE messages SET replay = NULL WHERE id = ?', [id]);

  /// Computes the counters and the preview of a session from its messages.
  void _recount(String sessionId) {
    final last = _db.selectOne(
      'SELECT * FROM messages WHERE session_id = ? '
      "AND role IN ('user', 'assistant') AND (active = 1 OR compacted = 1) "
      "AND COALESCE(display_kind, '') NOT IN ('hidden', 'compaction') "
      "AND content <> '' "
      'ORDER BY $_order DESC LIMIT 1',
      [sessionId],
    );
    final preview = last == null
        ? ''
        : _preview(
            MessageDraft(
              role: last.str('role'),
              at: last.time('timestamp'),
              text: last.str('content'),
              displayText: last.strOrNull('display_text'),
            ),
          );
    _db.run(
      '''
UPDATE sessions SET
  preview = ?,
  message_count = (
    SELECT count(*) FROM messages m WHERE m.session_id = sessions.id
      AND m.role IN ('user', 'assistant')
      AND (m.active = 1 OR m.compacted = 1)
      AND COALESCE(m.display_kind, '') NOT IN ('hidden', 'compaction')
  ),
  tool_call_count = (
    SELECT coalesce(sum(json_array_length(m.tool_calls)), 0) FROM messages m
    WHERE m.session_id = sessions.id AND (m.active = 1 OR m.compacted = 1)
  ),
  last_reply_at = (
    SELECT max(m.timestamp) FROM messages m WHERE m.session_id = sessions.id
      AND m.role = 'assistant' AND (m.active = 1 OR m.compacted = 1)
      AND COALESCE(m.display_kind, '') <> 'hidden'
  )
WHERE id = ?''',
      [preview, sessionId],
    );
  }

  /// Full-text search over what was said, best match first and at most one hit
  /// per session unless [sessionId] narrows it to one.
  List<SearchHit> search(
    String text, {
    String? agentId,
    String? sessionId,
    Set<String>? sources,
    Set<String> excludeSources = const {},
    int limit = 20,
    int offset = 0,
  }) {
    if (text.trim().isEmpty) return const [];
    final table = _needsTrigrams(text)
        ? 'messages_fts_trigram'
        : 'messages_fts';
    final match = table == 'messages_fts'
        ? matchExpression(text)
        : '"${text.trim().replaceAll('"', '""')}"';
    final filters = [
      '$table MATCH ?',
      '(m.active = 1 OR m.compacted = 1)',
      's.hidden = 0',
      if (agentId != null) 's.profile_name = ?',
      if (sessionId != null) 'm.session_id = ?',
      if (sources != null)
        's.source IN (${List.filled(sources.length, '?').join(', ')})',
      if (excludeSources.isNotEmpty)
        's.source NOT IN '
            '(${List.filled(excludeSources.length, '?').join(', ')})',
    ].join(' AND ');
    // Ranking looks at every match of a common word, so it must not build
    // snippets and read whole rows for them.
    final ranked = _db.select(
      '''
SELECT m.id AS message_id, m.session_id AS session_id
FROM $table
JOIN messages m ON m.id = $table.rowid
JOIN sessions s ON s.id = m.session_id
WHERE $filters
ORDER BY bm25($table), m.id DESC LIMIT 300''',
      [match, ?agentId, ?sessionId, ...?sources, ...excludeSources],
    );
    final seen = <String>{};
    final ids = [
      for (final row in ranked)
        if (sessionId != null || seen.add(row.str('session_id')))
          row.integer('message_id'),
    ];
    final hits = _hits(table, match, ids.skip(offset).take(limit).toList());
    return [for (final id in ids) ?hits[id]];
  }

  Map<int, SearchHit> _hits(String table, String match, List<int> ids) {
    if (ids.isEmpty) return const {};
    // The plus keeps FTS5 from evaluating the search once for each id.
    final rows = _db.select(
      '''
SELECT m.id AS message_id, m.role AS message_role, m.timestamp AS message_at,
  snippet($table, 0, '>>>', '<<<', '…', 24) AS snippet, s.*
FROM $table
JOIN messages m ON m.id = $table.rowid
JOIN sessions s ON s.id = m.session_id
WHERE $table MATCH ? AND +$table.rowid IN (${List.filled(ids.length, '?').join(', ')})''',
      [match, ...ids],
    );
    return {
      for (final row in rows)
        row.integer('message_id'): SearchHit(
          session: _codec.sessionFromRow(row),
          snippet: row.str('snippet'),
          messageId: row.integer('message_id'),
          role: row.str('message_role'),
          at: row.time('message_at'),
        ),
    };
  }

  /// Chinese, Japanese and Korean have no spaces, so words cannot be indexed.
  /// Trigrams need at least three characters.
  static bool _needsTrigrams(String text) =>
      text.trim().runes.length >= 3 && _unspaced.hasMatch(text);

  static final RegExp _unspaced = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}'
    r'\p{Script=Hangul}\p{Script=Thai}]',
    unicode: true,
  );
}
