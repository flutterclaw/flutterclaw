import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/refusal.dart';
import '../api/session.dart';
import 'codec.dart';
import 'state_db.dart';

/// Finds sessions and messages, by their traits or by their words.
final class SearchStore {
  const SearchStore(this._db, this._codec);

  final StateDb _db;
  final StoreCodec _codec;

  /// The conversations of the user, page by page.
  SessionPage sessions(SessionQuery query) {
    final where = <String>[];
    final args = <Object?>[];
    if (query.agentId case final agentId?) {
      where.add('profile_name = ?');
      args.add(agentId);
    }
    if (query.sources case final sources?) {
      where.add('source IN (${_marks(sources.length)})');
      args.addAll(sources);
    }
    if (query.excludeSources.isNotEmpty) {
      where.add('source NOT IN (${_marks(query.excludeSources.length)})');
      args.addAll(query.excludeSources);
    }
    if (query.archived case final archived?) {
      where.add('archived = ${archived ? 1 : 0}');
    }
    if (!query.includeHidden) where.add('hidden = 0');
    if (!query.includeChildren) {
      where.add("(parent_session_id IS NULL OR source <> 'subagent')");
    }
    // Sessions replaced by a reset stay readable but are not listed twice.
    if (!query.includeReplaced) where.add('next_session_id IS NULL');
    if (query.minMessages > 0) {
      where.add('message_count >= ?');
      args.add(query.minMessages);
    }
    if (query.text?.trim() case final text? when text.isNotEmpty) {
      final match = _matchExpression(text);
      where.add(
        '(row IN (SELECT rowid FROM sessions_fts WHERE sessions_fts MATCH ?) '
        r"OR preview LIKE ? ESCAPE '\')",
      );
      args
        ..add(match)
        ..add('%${_escapeLike(text)}%');
    }
    final filter = where.join(' AND ');
    final total = _db
        .selectOne('SELECT count(*) AS n FROM sessions WHERE $filter', args)!
        .integer('n');

    final column = switch (query.order) {
      SessionOrder.recentActivity => 'last_activity_at',
      SessionOrder.created => 'started_at',
    };
    final cursor = _decodeCursor(query.cursor);
    final rows = _db.select(
      'SELECT * FROM sessions WHERE $filter'
      '${cursor == null ? '' : ' AND ($column, id) < (?, ?)'} '
      'ORDER BY $column DESC, id DESC LIMIT ?'
      '${cursor == null ? ' OFFSET ?' : ''}',
      [
        ...args,
        if (cursor != null) ...[cursor.$1, cursor.$2],
        query.limit + 1,
        if (cursor == null) query.offset,
      ],
    );
    final page = [
      for (final row in rows.take(query.limit)) _codec.sessionFromRow(row),
    ];
    return SessionPage(
      sessions: page,
      total: total,
      // Who asks for none wants only the number.
      nextCursor: page.isEmpty || rows.length == page.length
          ? null
          : _encodeCursor(
              rows[page.length - 1].realOrNull(column)!,
              page.last.id,
            ),
    );
  }

  static String _marks(int count) => List.filled(count, '?').join(', ');

  static String _encodeCursor(double at, String id) =>
      base64UrlNoPad(utf8.encode(jsonEncode([at, id])));

  static (double, String)? _decodeCursor(String? cursor) {
    if (cursor == null || cursor.isEmpty) return null;
    try {
      if (jsonDecode(utf8.decode(base64UrlDecodeLenient(cursor))) case [
        final num at,
        final String id,
      ]) {
        return (at.toDouble(), id);
      }
    } on FormatException {
      // Reported below.
    }
    throw const RuntimeRefusal(
      RefusalReason.invalidParams,
      field: 'cursor',
      detail: 'The cursor is not valid.',
    );
  }

  /// Titles that match [text], best first.
  List<SessionRecord> titles(String text, {String? agentId, int limit = 20}) =>
      [
        for (final row in _db.select(
          '''
SELECT s.* FROM sessions_fts f JOIN sessions s ON s.row = f.rowid
WHERE sessions_fts MATCH ? AND s.hidden = 0 AND s.next_session_id IS NULL
  AND (? IS NULL OR s.profile_name = ?)
ORDER BY bm25(sessions_fts), s.last_activity_at DESC LIMIT ?''',
          [_matchExpression(text), agentId, agentId, limit],
        ))
          _codec.sessionFromRow(row),
      ];

  /// Full-text search over what was said, best match first and at most one hit
  /// per session unless [sessionId] narrows it to one; [exceptSessionId] is left
  /// out. It was said [after] one time, or at it, and [before] another one, by
  /// one of [roles]. With [isReplaced] only what a summary has taken the place
  /// of.
  List<SearchHit> messages(
    String text, {
    String? agentId,
    String? sessionId,
    String? exceptSessionId,
    Set<String>? sources,
    Set<String> excludeSources = const {},
    Set<String>? roles,
    DateTime? after,
    DateTime? before,
    bool isReplaced = false,
    int limit = 20,
    int offset = 0,
  }) {
    if (text.trim().isEmpty) return const [];
    final table = _needsTrigrams(text)
        ? 'messages_fts_trigram'
        : 'messages_fts';
    final match = table == 'messages_fts'
        ? _matchExpression(text)
        : '"${text.trim().replaceAll('"', '""')}"';
    final filters = <(String, Iterable<Object?>)>[
      ('$table MATCH ?', [match]),
      if (isReplaced)
        ('m.active = 0 AND m.compacted = 1', const [])
      else
        ('(m.active = 1 OR m.compacted = 1)', const []),
      ('s.hidden = 0', const []),
      if (agentId != null) ('s.profile_name = ?', [agentId]),
      if (sessionId != null) ('m.session_id = ?', [sessionId]),
      if (exceptSessionId != null) ('m.session_id <> ?', [exceptSessionId]),
      if (sources != null) ('s.source IN (${_marks(sources.length)})', sources),
      if (excludeSources.isNotEmpty)
        ('s.source NOT IN (${_marks(excludeSources.length)})', excludeSources),
      if (roles != null) ('m.role IN (${_marks(roles.length)})', roles),
      if (after != null) ('m.timestamp >= ?', [after.epochSeconds]),
      if (before != null) ('m.timestamp < ?', [before.epochSeconds]),
    ];
    // Ranking looks at every match of a common word, so it must not build
    // snippets and read whole rows for them.
    final ranked = _db.select(
      '''
SELECT m.id AS message_id, m.session_id AS session_id
FROM $table
JOIN messages m ON m.id = $table.rowid
JOIN sessions s ON s.id = m.session_id
WHERE ${[for (final (rule, _) in filters) rule].join(' AND ')}
ORDER BY bm25($table), m.id DESC LIMIT 300''',
      [for (final (_, values) in filters) ...values],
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

  /// The conversations of [agentId] in which one of [roles] said something
  /// [after] one time, or at it, and [before] another one, with the id of the
  /// first message. The latest come first, or those with [oldestFirst], but runs
  /// of routines behind all others: with one each hour they would hide what
  /// people have said.
  List<({SessionRecord session, int messageId})> saidIn({
    required String agentId,
    required Set<String> roles,
    DateTime? after,
    DateTime? before,
    Set<String> excludeIds = const {},
    Set<String> excludeSources = const {},
    bool oldestFirst = false,
    int limit = 20,
  }) {
    final filters = <(String, Iterable<Object?>)>[
      ('(m.active = 1 OR m.compacted = 1)', const []),
      (
        "COALESCE(m.display_kind, '') "
            "NOT IN ('hidden', 'compaction', 'failed_turn')",
        const [],
      ),
      ("(trim(m.content) <> '' OR m.media IS NOT NULL)", const []),
      ('s.hidden = 0', const []),
      ('s.profile_name = ?', [agentId]),
      ('m.session_id NOT IN (${_marks(excludeIds.length)})', excludeIds),
      ('s.source NOT IN (${_marks(excludeSources.length)})', excludeSources),
      ('m.role IN (${_marks(roles.length)})', roles),
      if (after != null) ('m.timestamp >= ?', [after.epochSeconds]),
      if (before != null) ('m.timestamp < ?', [before.epochSeconds]),
    ];
    // Beside a single min() SQLite puts the other fields of the same row.
    final rows = _db.select(
      '''
SELECT m.id AS message_id, m.timestamp AS message_at,
  min(COALESCE(m.position, m.id)) AS message_place, s.*
FROM messages m JOIN sessions s ON s.id = m.session_id
WHERE ${[for (final (rule, _) in filters) rule].join(' AND ')}
GROUP BY m.session_id
ORDER BY s.source = '${SessionSource.cron}',
  message_at ${oldestFirst ? 'ASC' : 'DESC'}, message_id LIMIT ?''',
      [for (final (_, values) in filters) ...values, limit],
    );
    return [
      for (final row in rows)
        (
          session: _codec.sessionFromRow(row),
          messageId: row.integer('message_id'),
        ),
    ];
  }

  Map<int, SearchHit> _hits(String table, String match, List<int> ids) {
    if (ids.isEmpty) return const {};
    // The plus keeps FTS5 from evaluating the search once for each id.
    final rows = _db.select(
      '''
SELECT m.id AS message_id, m.role AS message_role, m.timestamp AS message_at,
  m.display_kind AS message_kind, m.author_name AS message_author,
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
          authorName: row.strOrNull('message_author'),
          at: row.time('message_at'),
          isSummary: row.strOrNull('message_kind') == 'compaction',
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

/// Turns what a user typed into an FTS5 query: every word must occur, and the
/// last one may be incomplete.
String _matchExpression(String text) {
  final words = [
    for (final word in text.split(RegExp(r'[\s"]+')))
      if (word.contains(_wordCharacter)) '"$word"',
  ];
  // An empty phrase matches nothing, which is what a query of symbols finds.
  if (words.isEmpty) return '""';
  return '${words.join(' ')}*';
}

final RegExp _wordCharacter = RegExp(r'[\p{L}\p{N}]', unicode: true);

String _escapeLike(String text) =>
    text.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}');
