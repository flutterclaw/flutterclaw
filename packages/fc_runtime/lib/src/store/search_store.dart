import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/refusal.dart';
import '../api/session.dart';
import 'codec.dart';
import 'search_words.dart';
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
      final (named, values) = _named(SearchWords.of(text));
      where.add("($named OR preview LIKE ? ESCAPE '\\')");
      args
        ..addAll(values)
        ..add('%${escapeLike(text)}%');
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

  /// None where looking for any of the words, or inside others, finds no more
  /// than for all.
  static SearchWords _wordsOf(
    String text, {
    required bool anyWord,
    required bool insideWords,
  }) {
    final words = SearchWords.of(text);
    if (!anyWord && !insideWords) return words;
    return (anyWord ? words.loose : words.inside) ?? const SearchWords.none();
  }

  /// The condition for a session whose title has [words]. Without any nothing
  /// fits, which is what a search for symbols finds.
  static (String, List<String>) _named(SearchWords words) => words.isEmpty
      ? ('0', const [])
      : words.route == SearchRoute.words
      ? (
          'row IN (SELECT rowid FROM sessions_fts WHERE sessions_fts MATCH ?)',
          [words.expression],
        )
      // A title is short, and there are few of them.
      : words.conditionFor('title');

  /// Titles that match [text], best first. With [anyWord] those with some of its
  /// words count, with [insideWords] those with all of them in longer ones, and
  /// with [archived] only chats that are, or are not.
  List<SessionRecord> titles(
    String text, {
    String? agentId,
    Set<String>? sources,
    Set<String> excludeSources = const {},
    bool? archived,
    bool anyWord = false,
    bool insideWords = false,
    int limit = 20,
  }) {
    final words = _wordsOf(text, anyWord: anyWord, insideWords: insideWords);
    if (words.isEmpty) return const [];
    final isIndexed = words.route == SearchRoute.words;
    final (named, values) = isIndexed
        ? ('sessions_fts MATCH ?', [words.expression])
        : words.conditionFor('s.title');
    final (rank, ranked) = isIndexed
        ? ('bm25(sessions_fts)', const <String>[])
        : words.countIn('s.title');
    final filters = <(String, Iterable<Object?>)>[
      (named, values),
      ('s.hidden = 0 AND s.next_session_id IS NULL', const []),
      ..._inSessions(agentId, sources, excludeSources, archived),
    ];
    return [
      for (final row in _db.select(
        '''
SELECT s.* FROM sessions s
${isIndexed ? 'JOIN sessions_fts ON s.row = sessions_fts.rowid' : ''}
WHERE ${[for (final (rule, _) in filters) rule].join(' AND ')}
ORDER BY $rank ${isIndexed ? 'ASC' : 'DESC'}, s.last_activity_at DESC
LIMIT ?''',
        [for (final (_, values) in filters) ...values, ...ranked, limit],
      ))
        _codec.sessionFromRow(row),
    ];
  }

  /// Which sessions count. In the query, as what is left out of its answer has
  /// used up the limit.
  static List<(String, Iterable<Object?>)> _inSessions(
    String? agentId,
    Set<String>? sources,
    Set<String> excludeSources,
    bool? archived,
  ) => [
    if (agentId != null) ('s.profile_name = ?', [agentId]),
    if (sources != null) ('s.source IN (${_marks(sources.length)})', sources),
    if (excludeSources.isNotEmpty)
      ('s.source NOT IN (${_marks(excludeSources.length)})', excludeSources),
    if (archived != null) ('s.archived = ${archived ? 1 : 0}', const []),
  ];

  /// Full-text search over what was said, best match first and at most one hit
  /// per session unless [sessionId] narrows it to one; [exceptSessionId] is left
  /// out. It was said [after] one time, or at it, and [before] another one, by
  /// one of [roles]. With [isReplaced] only what a summary has taken the place
  /// of, with [anyWord] also what has only some of the words, and with
  /// [insideWords] what has all of them in longer ones.
  List<SearchHit> messages(
    String text, {
    String? agentId,
    String? sessionId,
    String? exceptSessionId,
    Set<String>? sources,
    Set<String> excludeSources = const {},
    bool? archived,
    Set<String>? roles,
    DateTime? after,
    DateTime? before,
    bool isReplaced = false,
    bool anyWord = false,
    bool insideWords = false,
    int limit = 20,
    int offset = 0,
  }) {
    final words = _wordsOf(text, anyWord: anyWord, insideWords: insideWords);
    if (words.isEmpty) return const [];
    final table = switch (words.route) {
      SearchRoute.words => 'messages_fts',
      SearchRoute.parts => 'messages_fts_trigram',
      SearchRoute.scan => null,
    };
    final filters = <(String, Iterable<Object?>)>[
      if (table != null)
        ('$table MATCH ?', [words.expression])
      else ...[
        // What the index of parts has.
        ("m.role IN ('user', 'assistant')", const []),
        ("COALESCE(m.display_kind, '') <> 'hidden'", const []),
        words.conditionFor('m.content'),
      ],
      if (isReplaced)
        ('m.active = 0 AND m.compacted = 1', const [])
      else
        ('(m.active = 1 OR m.compacted = 1)', const []),
      ('s.hidden = 0', const []),
      ..._inSessions(agentId, sources, excludeSources, archived),
      if (sessionId != null) ('m.session_id = ?', [sessionId]),
      if (exceptSessionId != null) ('m.session_id <> ?', [exceptSessionId]),
      if (roles != null) ('m.role IN (${_marks(roles.length)})', roles),
      if (after != null) ('m.timestamp >= ?', [after.epochSeconds]),
      if (before != null) ('m.timestamp < ?', [before.epochSeconds]),
    ];
    final (score, scores) = switch (table) {
      final table? => ('bm25($table)', const <String>[]),
      null => switch (words.countIn('m.content')) {
        (final count, final values) => ('-$count', values),
      },
    };
    // Ranking looks at every match of a common word, so it must not build
    // snippets and read whole rows for them. Each session has one place before
    // the limit counts, or a long one would take all. Nothing but the index can
    // tell the score, so the matches have to be there before they are grouped,
    // and CROSS JOIN keeps SQLite from asking it once for each message.
    final found = _db.select(
      '''
WITH found AS MATERIALIZED (
  SELECT m.id AS message_id, m.session_id AS session_id, $score AS score
  FROM ${table == null ? 'messages m' : '$table CROSS JOIN messages m ON m.id = $table.rowid'}
  CROSS JOIN sessions s ON s.id = m.session_id
  WHERE ${[for (final (rule, _) in filters) rule].join(' AND ')}
)
SELECT message_id FROM ${sessionId != null ? 'found' : '''
(SELECT *, row_number() OVER (
  PARTITION BY session_id ORDER BY score, message_id DESC
) AS place FROM found) WHERE place = 1'''}
ORDER BY score, message_id DESC LIMIT ? OFFSET ?''',
      [...scores, for (final (_, values) in filters) ...values, limit, offset],
    );
    final ids = [for (final row in found) row.integer('message_id')];
    final hits = _hits(table, words, ids);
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

  Map<int, SearchHit> _hits(String? table, SearchWords words, List<int> ids) {
    if (ids.isEmpty) return const {};
    // The plus keeps FTS5 from evaluating the search once for each id. Where
    // every letter counts as a word, a text with spaces needs more of them.
    final rows = _db.select(
      '''
SELECT m.id AS message_id, m.role AS message_role, m.timestamp AS message_at,
  m.display_kind AS message_kind, m.author_name AS message_author,
  ${table == null ? 'm.content' : "snippet($table, 0, '>>>', '<<<', '…', ${words.isInside ? 64 : 24})"}
  AS snippet, s.*
FROM messages m
${table == null ? '' : 'JOIN $table ON m.id = $table.rowid'}
JOIN sessions s ON s.id = m.session_id
WHERE ${table == null ? 'm.id' : '$table MATCH ? AND +$table.rowid'} IN (${_marks(ids.length)})''',
      [if (table != null) words.expression, ...ids],
    );
    return {
      for (final row in rows)
        row.integer('message_id'): SearchHit(
          session: _codec.sessionFromRow(row),
          snippet: table == null
              ? words.excerptOf(row.str('snippet'))
              : row.str('snippet'),
          messageId: row.integer('message_id'),
          role: row.str('message_role'),
          authorName: row.strOrNull('message_author'),
          at: row.time('message_at'),
          isSummary: row.strOrNull('message_kind') == 'compaction',
        ),
    };
  }
}
