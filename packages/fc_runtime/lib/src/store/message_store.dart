import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/session.dart';
import 'codec.dart';
import 'state_db.dart';
import 'stored_replay.dart';

/// What happened to the outside world when a tool call ended.
enum ToolEffect {
  executed('executed'),
  notExecuted('not_executed'),

  /// The call was running when the turn or the process ended, or nobody heard
  /// how it went.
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

  /// The same with [data] beside what is there.
  MessageDraft withDisplayData(JsonMap data) => MessageDraft(
    role: role,
    at: at,
    text: text,
    apiText: apiText,
    media: media,
    toolCalls: toolCalls,
    toolCallId: toolCallId,
    toolName: toolName,
    isError: isError,
    effect: effect,
    reasoning: reasoning,
    replay: replay,
    finish: finish,
    model: model,
    usage: usage,
    displayKind: displayKind,
    displayText: displayText,
    displayData: {...displayData, ...data},
    submissionId: submissionId,
    externalId: externalId,
    authorName: authorName,
    turnId: turnId,
  );
}

/// A stored message with what only the model needs.
@immutable
final class HistoryRow {
  const HistoryRow({
    required this.message,
    this.apiText,
    this.replay,
    this.effect,
    this.authorName,
    this.sendsMedia = true,
  });

  final MessageRecord message;
  final String? apiText;
  final StoredReplay? replay;
  final String? effect;
  String? get turnId => message.turnId;
  final String? authorName;

  /// Whether the model still gets the media, or only the text.
  final bool sendsMedia;

  /// Text for the model.
  String get modelText => apiText ?? message.text;
}

final class MessageStore {
  MessageStore(this._db, this._codec);

  static const String _order = 'COALESCE(position, id)';

  /// Set in the display data of a summary of text from strangers.
  static const String untrustedKey = 'untrusted';

  /// Under it stands what a row tells the model of changed skills.
  static const String skillNewsKey = 'skill_news';

  /// In the display data of an answer that did not reach the messenger it was
  /// for, see [noteDelivery].
  static const String deliveryKey = 'delivery';

  /// In the display data of an answer: the pictures from the web in it that can
  /// be loaded without asking.
  static const String picturesKey = 'pictures';

  final StateDb _db;
  final StoreCodec _codec;

  /// What [history] read last. It is not kept from the garbage collector: a
  /// long conversation takes megabytes.
  ({String sessionId, int revision, WeakReference<List<HistoryRow>> rows})?
  _lastHistory;

  /// Stores a message and brings the counters of its session up to date.
  /// Without [isNews] an answer leaves the chat as read as it was: whoever it is
  /// for reads it somewhere else. Returns the row id.
  int append(
    String sessionId,
    MessageDraft draft, {
    bool isNews = true,
  }) => _db.transaction(() {
    final id = _insert(sessionId, draft);
    final isVisible = draft.displayKind != 'hidden' && draft.role != 'system';
    final isChat = draft.role == 'user' || draft.role == 'assistant';
    // Why a turn failed is told in the chat itself. In a list it would stand
    // for what was said there, and name a chat that has no title.
    final isSaid = isVisible && isChat && draft.displayKind != 'failed_turn';
    final preview = isSaid ? _preview(draft) : '';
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
        if (isNews &&
            isVisible &&
            draft.role == 'assistant' &&
            draft.text.isNotEmpty)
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

  /// The message [id] of whatever session it is in.
  MessageRecord? findAnywhere(int id) {
    final row = _db.selectOne('SELECT * FROM messages WHERE id = ?', [id]);
    return row == null ? null : _codec.messageFromRow(row);
  }

  /// Whether a message of the session was sent under [submissionId]. Reads the
  /// whole session, so ask only about what a service repeats.
  bool hasSubmission(String sessionId, String submissionId) =>
      _db.selectOne(
        'SELECT 1 FROM messages WHERE session_id = ? AND submission_id = ? '
        'LIMIT 1',
        [sessionId, submissionId],
      ) !=
      null;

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
      if (query.after != null) ' AND timestamp >= ?',
      if (query.before != null) ' AND timestamp < ?',
      if (query.roles case final roles?)
        ' AND role IN (${List.filled(roles.length, '?').join(', ')})',
      if (query.onlySaid)
        " AND COALESCE(display_kind, '') <> 'hidden' "
            "AND (trim(content) <> '' OR media IS NOT NULL)",
    ].join();
    final rows = _db.select(
      'SELECT * FROM messages WHERE $visible$bounds '
      'ORDER BY $_order ${backwards ? 'DESC' : 'ASC'} LIMIT ? OFFSET ?',
      [
        sessionId,
        ?query.beforeId,
        ?query.afterId,
        ?query.after?.epochSeconds,
        ?query.before?.epochSeconds,
        ...?query.roles,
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

  /// Files of conversations with [agentId] whose hash begins with
  /// [hashPrefix], also of messages the model no longer sees.
  List<MediaPart> mediaOfAgent(String agentId, {required String hashPrefix}) {
    final wanted = '"sha256":"$hashPrefix';
    return [
      for (final row in _db.select(
        'SELECT DISTINCT media FROM messages WHERE media IS NOT NULL '
        'AND instr(media, ?) > 0 AND session_id IN '
        '(SELECT id FROM sessions WHERE profile_name = ?)',
        [wanted, agentId],
      ))
        for (final part in _codec.decodeMedia(row.str('media')))
          if (part.blob.sha256.startsWith(hashPrefix)) part,
    ];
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

  /// Whether any text of the kind [marker] begins is in what the model still
  /// sees: in the result of a tool, in what was added to a message of the user,
  /// or behind a summary.
  bool showsText(String sessionId, {required String marker}) =>
      _db.selectOne(
        'SELECT 1 FROM messages WHERE session_id = ? AND active = 1 AND ('
        "role = 'tool' AND instr(content, ?) > 0 OR "
        "role = 'user' AND instr(COALESCE(api_content, ''), ?) > 0 OR "
        "display_kind = 'compaction' AND "
        "json_extract(display_metadata, '\$.$untrustedKey') = 1) LIMIT 1",
        [sessionId, marker, marker],
      ) !=
      null;

  /// When the last message of a person in one of [sessionIds] was stored of which
  /// the model read a text that begins with [opening]. Not one that was taken back.
  DateTime? lastBegunWith(String opening, Set<String> sessionIds) {
    DateTime? last;
    for (final id in sessionIds) {
      final at = _db
          .selectOne(
            'SELECT timestamp FROM messages WHERE session_id = ? '
            "AND role = 'user' AND (active = 1 OR compacted = 1) "
            'AND substr(api_content, 1, ?) = ? ORDER BY $_order DESC LIMIT 1',
            [id, opening.length, opening],
          )
          ?.timeOrNull('timestamp');
      if (at != null && (last == null || at.isAfter(last))) last = at;
    }
    return last;
  }

  /// What the model still sees last of changed skills, as [skillNewsKey] has it.
  JsonMap? lastSkillNews(String sessionId) {
    final row = _db.selectOne(
      'SELECT * FROM messages WHERE session_id = ? AND active = 1 '
      'AND instr(display_metadata, ?) > 0 ORDER BY $_order DESC LIMIT 1',
      [sessionId, '"$skillNewsKey":'],
    );
    return row == null
        ? null
        : _codec.messageFromRow(row).displayData.object(skillNewsKey);
  }

  /// The latest answer people see that is not of the turn [exceptTurn].
  MessageRecord? lastAnswer(String sessionId, {String? exceptTurn}) {
    final row = _db.selectOne(
      'SELECT * FROM messages WHERE session_id = ? AND active = 1 '
      "AND role = 'assistant' AND display_kind IS NULL "
      "AND tool_calls IS NULL AND trim(content) <> '' "
      'AND turn_id IS NOT ? ORDER BY $_order DESC LIMIT 1',
      [sessionId, exceptTurn],
    );
    return row == null ? null : _codec.messageFromRow(row);
  }

  /// Adds [data] to what the row [id] is shown with.
  void addDisplayData(int id, JsonMap data) => _db.run(
    'UPDATE messages SET display_metadata = '
    "json_patch(COALESCE(display_metadata, '{}'), ?) WHERE id = ?",
    [jsonEncode(data), id],
  );

  /// Whether [address] is in what one of [tools] found in this conversation, and
  /// is not there only because the agent wrote it into a request before.
  bool hasFound(
    String sessionId,
    String address, {
    required Set<String> tools,
  }) {
    const seen = 'session_id = ? AND (active = 1 OR compacted = 1)';
    final names = List.filled(tools.length, '?').join(', ');
    // More letters behind it would make it another address.
    final whole = RegExp(
      '${RegExp.escape(address)}(?![.,;!]*[\\w%/?=&#~+:@-])',
    );
    final isThere = _db
        .select(
          "SELECT content FROM messages WHERE $seen AND role = 'tool' "
          'AND is_error = 0 AND tool_name IN ($names) AND instr(content, ?) > 0',
          [sessionId, ...tools, address],
        )
        .any((row) => whole.hasMatch(row.str('content')));
    return isThere &&
        !_db
            .select(
              'SELECT tool_calls FROM messages WHERE $seen '
              'AND tool_calls IS NOT NULL',
              [sessionId],
            )
            .expand((row) => decodeToolCalls(row.str('tool_calls')))
            .any(
              (call) => _says(
                tryDecodeJsonObject(call.argumentsJson) ?? call.argumentsJson,
                address,
              ),
            );
  }

  static bool _says(Object? value, String text) => switch (value) {
    final String value => value.contains(text),
    final List<Object?> list => list.any((item) => _says(item, text)),
    final Map<Object?, Object?> map => map.values.any(
      (item) => _says(item, text),
    ),
    _ => false,
  };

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
    authorName: row.strOrNull('author_name'),
    sendsMedia: row.flag('api_media'),
  );

  /// The turns that [rewind] to [messageId] would take away, or a part of them.
  Set<String> turnsFrom(String sessionId, int messageId) => {
    for (final row in _db.select(
      'SELECT DISTINCT turn_id FROM messages '
      'WHERE session_id = ? AND turn_id IS NOT NULL '
      'AND (active = 1 OR compacted = 1) '
      // A summary is newer than the messages around it.
      "AND COALESCE(display_kind, '') <> 'compaction' "
      'AND $_order >= (SELECT $_order FROM messages WHERE id = ?)',
      [sessionId, messageId],
    ))
      row.str('turn_id'),
  };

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
    bool isNews = true,
  }) => _db.transaction(() {
    _db.run(
      'UPDATE messages SET content = ?, api_content = ?, display_kind = NULL, '
      'finish_reason = COALESCE(?, finish_reason) WHERE id = ?',
      [text, apiText, finish, id],
    );
    final row = _db.selectOne(
      'SELECT session_id, timestamp FROM messages WHERE id = ?',
      [id],
    );
    if (row == null) return;
    final sessionId = row.str('session_id');
    _recount(sessionId);
    if (!isNews) return;
    _db.run(
      'UPDATE sessions SET last_reply_at = MAX(COALESCE(last_reply_at, 0), ?) '
      'WHERE id = ?',
      [row.realOrNull('timestamp'), sessionId],
    );
  });

  /// Notes at the answer of a turn what became of sending it to a messenger, or
  /// takes the note away when [fate] is null. Returns the row of the answer, or
  /// null when nothing had to change.
  int? noteDelivery(String sessionId, String turnId, JsonMap? fate) {
    final row = _db.selectOne(
      "SELECT id, json_extract(display_metadata, '\$.$deliveryKey') AS fate "
      'FROM messages WHERE session_id = ? AND turn_id = ? '
      "AND role = 'assistant' AND display_kind IS NULL "
      'ORDER BY $_order DESC LIMIT 1',
      [sessionId, turnId],
    );
    final next = fate == null ? null : jsonEncode(fate);
    if (row == null || row.strOrNull('fate') == next) return null;
    final id = row.integer('id');
    final change = next == null
        ? "json_remove(display_metadata, '\$.$deliveryKey')"
        : "json_set(COALESCE(display_metadata, '{}'), '\$.$deliveryKey', "
              'json(?))';
    _db.run('UPDATE messages SET display_metadata = $change WHERE id = ?', [
      ?next,
      id,
    ]);
    return id;
  }

  /// What [noteDelivery] has noted at the last answer in [sessionId] after
  /// [since] that its messenger does not have. Null when there is none.
  JsonMap? undelivered(
    String sessionId, {
    required DateTime since,
  }) => tryDecodeJsonObject(
    _db
        .selectOne(
          "SELECT json_extract(display_metadata, '\$.$deliveryKey') AS fate "
          'FROM messages WHERE session_id = ? AND timestamp >= ? '
          "AND role = 'assistant' AND fate IS NOT NULL "
          'ORDER BY $_order DESC LIMIT 1',
          [sessionId, since.epochSeconds],
        )
        ?.strOrNull('fate'),
  );

  /// Stops sending the media of a message to the model.
  void omitMedia(int id) =>
      _db.run('UPDATE messages SET api_media = 0 WHERE id = ?', [id]);

  /// Changes what the model reads for a message, without touching what people
  /// see. Used to shorten old tool results.
  void setModelText(int id, String text) =>
      _db.run('UPDATE messages SET api_content = ? WHERE id = ?', [text, id]);

  /// Remembers what is said in the recordings among the files of a message.
  void setMedia(int id, List<MediaPart> media) => _db.run(
    'UPDATE messages SET media = ? WHERE id = ?',
    [_codec.encodeMedia(media), id],
  );

  /// Adds [words], which the author spoke, to what people see and find of a
  /// message.
  void addSpoken(int id, String words) => _db.transaction(() {
    final row = _db.selectOne(
      'SELECT session_id, content, display_text FROM messages WHERE id = ?',
      [id],
    );
    if (row == null) return;
    String joined(String text) =>
        text.trim().isEmpty ? words : '$text\n\n$words';
    final shown = row.strOrNull('display_text');
    _db.run('UPDATE messages SET content = ?, display_text = ? WHERE id = ?', [
      joined(row.str('content')),
      shown == null ? null : joined(shown),
      id,
    ]);
    _recount(row.str('session_id'));
  });

  /// Replaces what people see and find of a message, and what the model reads.
  /// For words that were spoken and are understood better by now.
  void setText(int id, {required String text, required String apiText}) =>
      _db.transaction(() {
        final row = _db.selectOne(
          'SELECT session_id FROM messages WHERE id = ?',
          [id],
        );
        if (row == null) return;
        _db.run(
          'UPDATE messages SET content = ?, api_content = ? WHERE id = ?',
          [text, apiText, id],
        );
        _recount(row.str('session_id'));
      });

  /// Stops sending the state of its provider with an answer.
  void forgetReplay(int id) =>
      _db.run('UPDATE messages SET replay = NULL WHERE id = ?', [id]);

  /// Computes the counters and the preview of a session from its messages. An
  /// answer that was no news when it was stored is none now, so the time of the
  /// last one that was can only go back.
  void _recount(String sessionId) {
    final last = _db.selectOne(
      'SELECT * FROM messages WHERE session_id = ? '
      "AND role IN ('user', 'assistant') AND (active = 1 OR compacted = 1) "
      "AND COALESCE(display_kind, '') "
      "NOT IN ('hidden', 'compaction', 'failed_turn') "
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
  last_reply_at = MIN(last_reply_at, (
    SELECT max(m.timestamp) FROM messages m WHERE m.session_id = sessions.id
      AND m.role = 'assistant' AND (m.active = 1 OR m.compacted = 1)
      AND COALESCE(m.display_kind, '') <> 'hidden'
  ))
WHERE id = ?''',
      [preview, sessionId],
    );
  }
}
