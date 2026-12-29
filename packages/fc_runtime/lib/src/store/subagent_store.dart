import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart' show Row;

import '../api/principal.dart';
import '../api/prompt.dart';
import 'codec.dart';
import 'state_db.dart';

/// A task a turn handed to another session.
@immutable
final class SubagentRow {
  const SubagentRow({
    required this.id,
    required this.parentSessionId,
    required this.parentPrincipal,
    required this.sessionId,
    required this.goal,
    required this.status,
    required this.createdAt,
    this.parentTurnId,
    this.deliver,
    this.result = '',
    this.wasReported = false,
  });

  final String id;
  final String parentSessionId;
  final String? parentTurnId;

  /// Who the parent turn worked for. The subagent may do no more than that, and
  /// its result comes back in that name.
  final Principal parentPrincipal;

  /// Where the parent turn sends its reply, which is also where the answer to
  /// the result goes.
  final DeliveryTarget? deliver;

  /// The session the subagent works in.
  final String sessionId;
  final String goal;

  /// `queued`, `running`, `completed`, `failed` or `interrupted`.
  final String status;
  final String result;

  /// Whether the parent session was told the result.
  final bool wasReported;
  final DateTime createdAt;

  bool get isOver => status != 'queued' && status != 'running';
}

/// The subagents, kept so that a result reaches the parent session exactly once
/// even if the process ends in between.
final class SubagentStore {
  SubagentStore(this._db);

  final StateDb _db;

  void add(SubagentRow row) => _db.run(
    'INSERT INTO subagents (id, parent_session_id, parent_turn_id, '
    'parent_principal, deliver, session_id, goal, status, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      row.id,
      row.parentSessionId,
      row.parentTurnId,
      canonicalJson(principalToJson(row.parentPrincipal)),
      switch (row.deliver) {
        final target? => canonicalJson(target.toJson()),
        null => null,
      },
      row.sessionId,
      row.goal,
      row.status,
      row.createdAt.epochSeconds,
    ],
  );

  SubagentRow? find(String id) =>
      _one('SELECT * FROM subagents WHERE id = ?', id);

  SubagentRow? ofSession(String sessionId) =>
      _one('SELECT * FROM subagents WHERE session_id = ?', sessionId);

  SubagentRow? _one(String sql, String arg) {
    final row = _db.selectOne(sql, [arg]);
    return row == null ? null : _fromRow(row);
  }

  /// Gives a helper that is done another task, for whoever asks now.
  void restart(SubagentRow row) => _db.run(
    'UPDATE subagents SET parent_session_id = ?, parent_turn_id = ?, '
    'parent_principal = ?, deliver = ?, goal = ?, status = ?, created_at = ?, '
    "result = '', reported = 0 WHERE id = ?",
    [
      row.parentSessionId,
      row.parentTurnId,
      canonicalJson(principalToJson(row.parentPrincipal)),
      switch (row.deliver) {
        final target? => canonicalJson(target.toJson()),
        null => null,
      },
      row.goal,
      row.status,
      row.createdAt.epochSeconds,
      row.id,
    ],
  );

  /// The subagent that works in [sessionId], the one that started it, and so on
  /// up to the one a conversation started. Empty for any other session.
  List<SubagentRow> chainOf(String sessionId) {
    final chain = <SubagentRow>[];
    final seen = <String>{};
    for (String? id = sessionId; id != null && seen.add(id);) {
      final row = ofSession(id);
      if (row != null) chain.add(row);
      id = row?.parentSessionId;
    }
    return chain;
  }

  /// The conversation [sessionId] works for in the end; itself when nobody
  /// started it.
  String rootOf(String sessionId) =>
      chainOf(sessionId).lastOrNull?.parentSessionId ?? sessionId;

  /// Every subagent below a session, also those that others of them started.
  List<SubagentRow> below(String sessionId) {
    final found = <SubagentRow>[];
    final sessions = [sessionId];
    for (var i = 0; i < sessions.length; i++) {
      for (final row in of(sessions[i])) {
        if (sessions.contains(row.sessionId)) continue;
        found.add(row);
        sessions.add(row.sessionId);
      }
    }
    return found;
  }

  /// Whether a session has subagents that are at work, or whose results it was
  /// not given yet.
  bool isAwaited(String parentSessionId) =>
      _db.selectOne(
        'SELECT 1 FROM subagents WHERE parent_session_id = ? '
        "AND (status IN ('queued', 'running') OR reported = 0) LIMIT 1",
        [parentSessionId],
      ) !=
      null;

  /// The latest subagents that conversations of an agent have started.
  List<SubagentRow> latestOf(String agentId, {required int limit}) => [
    for (final row in _db.select(
      'SELECT a.* FROM subagents a '
      'JOIN sessions s ON s.id = a.parent_session_id '
      'WHERE s.profile_name = ? ORDER BY a.created_at DESC, a.rowid DESC '
      'LIMIT ?',
      [agentId, limit],
    ))
      _fromRow(row),
  ];

  /// Newest first.
  List<SubagentRow> of(String parentSessionId) => [
    for (final row in _db.select(
      'SELECT * FROM subagents WHERE parent_session_id = ? '
      'ORDER BY created_at DESC, rowid DESC',
      [parentSessionId],
    ))
      _fromRow(row),
  ];

  /// Everything queued, running or not reported yet, oldest first.
  List<SubagentRow> get open => [
    for (final row in _db.select(
      'SELECT * FROM subagents '
      "WHERE status IN ('queued', 'running') OR reported = 0 "
      'ORDER BY created_at, rowid',
    ))
      _fromRow(row),
  ];

  void setStatus(String id, String status, {String? result}) => _db.run(
    'UPDATE subagents SET status = ?, result = COALESCE(?, result) '
    'WHERE id = ?',
    [status, result, id],
  );

  /// Ends what was under way, and nobody is told the results.
  void closeAll() => _db.run(
    'UPDATE subagents SET reported = 1, status = CASE '
    "WHEN status IN ('queued', 'running') THEN 'interrupted' ELSE status END "
    "WHERE status IN ('queued', 'running') OR reported = 0",
  );

  void markReported(String id) =>
      _db.run('UPDATE subagents SET reported = 1 WHERE id = ?', [id]);

  static SubagentRow _fromRow(Row row) => SubagentRow(
    id: row.str('id'),
    parentSessionId: row.str('parent_session_id'),
    parentTurnId: row.strOrNull('parent_turn_id'),
    parentPrincipal: principalFromJson(
      tryDecodeJsonObject(row.str('parent_principal'))!,
    ),
    deliver: switch (tryDecodeJsonObject(row.strOrNull('deliver'))) {
      final target? => DeliveryTarget.fromJson(target),
      null => null,
    },
    sessionId: row.str('session_id'),
    goal: row.str('goal'),
    status: row.str('status'),
    result: row.str('result'),
    wasReported: row.flag('reported'),
    createdAt: row.time('created_at'),
  );
}
