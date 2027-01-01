import 'dart:math';

import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import '../tools/pipeline/untrusted.dart' show unsureAuthorOpening;
import 'codec.dart';
import 'state_db.dart';

/// Who wrote what in a conversation, without anything else about it.
@immutable
final class TranscriptRow {
  const TranscriptRow({
    required this.place,
    required this.role,
    required this.text,
    required this.apiText,
    required this.calls,
    required this.callId,
    required this.toolName,
    required this.isHidden,
    required this.submissionId,
  });

  /// Grows from row to row.
  final double place;
  final String role;
  final String text;
  final String? apiText;
  final List<ToolCallPart> calls;
  final String? callId;
  final String? toolName;
  final bool isHidden;
  final String? submissionId;
}

/// Searches whole conversations, for those who have to know everything that was
/// said and not only what the model still sees: also what a summary has
/// replaced, but neither the summaries nor what was taken back.
///
/// The database does the searching, because a long conversation holds millions
/// of characters.
final class TranscriptStore {
  TranscriptStore(this._db);

  final StateDb _db;

  static const String _place = 'COALESCE(position, id)';
  static const String _counts = '(active = 1 OR compacted = 1)';

  /// Where the last row of [sessionId] is, or 0.
  double lastPlace(String sessionId) =>
      _db
          .selectOne(
            'SELECT $_place AS place FROM messages WHERE session_id = ? '
            'ORDER BY $_place DESC LIMIT 1',
            [sessionId],
          )
          ?.realOrNull('place') ??
      0;

  /// The next [limit] rows of [sessionId] behind [after] and up to [upTo] with
  /// [text] in them, oldest first. Capital letters of the alphabet do not count,
  /// and calls are also found when a part of them is written in codes.
  List<TranscriptRow> mentioning(
    String text,
    String sessionId, {
    required double after,
    required double upTo,
    required int limit,
  }) => [
    for (final row in _db.select(
      '''
SELECT $_place AS place, role, content, api_content, tool_calls, tool_call_id,
  tool_name, display_kind, submission_id
FROM messages
WHERE session_id = ?1 AND $_place > ?2 AND $_place <= ?3 AND $_counts
  AND role IN ('user', 'assistant', 'tool')
  AND COALESCE(display_kind, '') <> 'compaction'
  AND (content LIKE ?4 OR api_content LIKE ?4 OR tool_calls LIKE ?4
    OR tool_calls LIKE '%\\u00%')
ORDER BY $_place LIMIT ?5''',
      [sessionId, after, upTo, '%$text%', limit],
    ))
      TranscriptRow(
        place: row.realOrNull('place')!,
        role: row.str('role'),
        text: row.str('content'),
        apiText: row.strOrNull('api_content'),
        calls: decodeToolCalls(row.strOrNull('tool_calls')),
        callId: row.strOrNull('tool_call_id'),
        toolName: row.strOrNull('tool_name'),
        isHidden: row.strOrNull('display_kind') == 'hidden',
        submissionId: row.strOrNull('submission_id'),
      ),
  ];

  /// The calls in [sessionId] before [place], the last one first.
  Iterable<ToolCallPart> callsBefore(String sessionId, double place) sync* {
    var before = place;
    while (true) {
      final rows = _db.select(
        'SELECT $_place AS place, tool_calls FROM messages '
        'WHERE session_id = ? AND $_place < ? AND $_counts '
        "AND role = 'assistant' AND tool_calls IS NOT NULL "
        'ORDER BY $_place DESC LIMIT 50',
        [sessionId, before],
      );
      for (final row in rows) {
        yield* decodeToolCalls(row.strOrNull('tool_calls')).reversed;
        before = row.realOrNull('place')!;
      }
      if (rows.isEmpty) return;
    }
  }

  /// Whether the call [callId] that was made at [place] was carried out. Null
  /// while it has no result.
  bool? wasExecuted(String sessionId, String callId, double place) =>
      switch (_resultOf(sessionId, callId, place)) {
        (:final effect) => effect == 'executed',
        null => null,
      };

  ({String? effect})? _resultOf(
    String sessionId,
    String callId,
    double place,
  ) => switch (_db.selectOne(
    'SELECT effect_disposition FROM messages '
    'WHERE session_id = ? AND $_place > ? AND $_counts '
    "AND role = 'tool' AND tool_call_id = ? ORDER BY $_place LIMIT 1",
    [sessionId, place, callId],
  )) {
    final row? => (effect: row.strOrNull('effect_disposition')),
    null => null,
  };

  /// The calls in [sessionId] that were carried out, or may have been: the
  /// process ended while they were under way.
  Iterable<ToolCallPart> begunCalls(String sessionId) sync* {
    for (final (place, call) in callsOf(sessionId)) {
      final effect = _resultOf(sessionId, call.id, place)?.effect;
      if (const {'executed', 'unknown'}.contains(effect)) yield call;
    }
  }

  /// The calls of [tools] in [sessionId] that did something, oldest first.
  List<ToolCallPart> doneCalls(String sessionId, Set<String> tools) => [
    for (final (place, call) in callsOf(sessionId, tools))
      if (wasExecuted(sessionId, call.id, place) ?? false) call,
  ];

  /// The calls of [tools] in [sessionId], or all of them, with their places,
  /// oldest first.
  Iterable<(double, ToolCallPart)> callsOf(
    String sessionId, [
    Set<String>? tools,
  ]) sync* {
    final rows = _db.select(
      'SELECT $_place AS place, tool_calls FROM messages '
      "WHERE session_id = ? AND $_counts AND role = 'assistant' "
      'AND tool_calls IS NOT NULL ORDER BY $_place',
      [sessionId],
    );
    for (final row in rows) {
      for (final call in decodeToolCalls(row.strOrNull('tool_calls'))) {
        if (tools == null || tools.contains(call.name)) {
          yield (row.realOrNull('place')!, call);
        }
      }
    }
  }

  /// The place of the first text in [sessionId] that has one of [markers] in it:
  /// in the result of a tool, or in what was added to a message. Null when there
  /// is none.
  double? firstWith(Iterable<String> markers, String sessionId) {
    final places = [
      for (final marker in markers)
        ?_db
            .selectOne(
              'SELECT MIN($_place) AS place FROM messages WHERE session_id = ? '
              "AND (role = 'tool' AND instr(content, ?) > 0 OR "
              "role = 'user' AND instr(COALESCE(api_content, ''), ?) > 0)",
              [sessionId, marker, marker],
            )
            ?.realOrNull('place'),
    ];
    return places.isEmpty ? null : places.reduce(min);
  }

  /// Whether one of [words] stands in a text of [sessionId] before [place], also
  /// in a summary. What came as a message counts only with [alsoByUser].
  bool isNamedBefore(
    String sessionId,
    double place,
    Iterable<String> words, {
    required bool alsoByUser,
  }) => words.any(
    (word) =>
        _db.selectOne(
          'SELECT 1 FROM messages WHERE session_id = ? AND $_place < ? '
          "AND (? OR role <> 'user' OR display_kind = 'compaction') "
          'AND (instr(lower(content), lower(?)) > 0 '
          "OR instr(lower(COALESCE(api_content, '')), lower(?)) > 0) LIMIT 1",
          [sessionId, place, alsoByUser ? 1 : 0, word, word],
        ) !=
        null,
  );

  /// Whether [words] stand in a message somebody has written in [sessionId],
  /// one after the other. Capital letters do not count.
  bool isSaid(String sessionId, String words) =>
      _db.selectOne(
        'SELECT 1 FROM messages WHERE session_id = ? AND $_counts '
        "AND role = 'user' "
        "AND COALESCE(display_kind, '') NOT IN ('hidden', 'compaction') "
        'AND instr(lower(content), lower(?)) > 0 '
        "AND instr(COALESCE(api_content, ''), ?) = 0 LIMIT 1",
        [sessionId, words, unsureAuthorOpening],
      ) !=
      null;

  /// What the model read of the messages in [sessionId] that have [marker] in it.
  List<String> readWith(String marker, String sessionId) => [
    for (final row in _db.select(
      'SELECT api_content FROM messages WHERE session_id = ? '
      "AND role = 'user' AND instr(COALESCE(api_content, ''), ?) > 0",
      [sessionId, marker],
    ))
      ?row.strOrNull('api_content'),
  ];

  /// What somebody has written in [sessionId], as in [isSaid].
  List<String> allSaid(String sessionId) => [
    for (final row in _db.select(
      'SELECT content FROM messages WHERE session_id = ? AND $_counts '
      "AND role = 'user' "
      "AND COALESCE(display_kind, '') NOT IN ('hidden', 'compaction') "
      "AND instr(COALESCE(api_content, ''), ?) = 0",
      [sessionId, unsureAuthorOpening],
    ))
      ?row.strOrNull('content'),
  ];

  /// The last message somebody has written in [sessionId] that has [words] in
  /// it, as in [isSaid].
  String? lastSaid(String sessionId, String words) => _db
      .selectOne(
        'SELECT content FROM messages WHERE session_id = ? AND $_counts '
        "AND role = 'user' "
        "AND COALESCE(display_kind, '') NOT IN ('hidden', 'compaction') "
        'AND instr(lower(content), lower(?)) > 0 '
        "AND instr(COALESCE(api_content, ''), ?) = 0 "
        'ORDER BY $_place DESC LIMIT 1',
        [sessionId, words, unsureAuthorOpening],
      )
      ?.str('content');
}
