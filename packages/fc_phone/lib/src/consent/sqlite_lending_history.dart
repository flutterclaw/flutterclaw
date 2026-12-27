import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:sqlite3/sqlite3.dart';

import 'borrower.dart';
import 'lending_db.dart';
import 'lending_request.dart';

/// [LendingHistory] in `lending.db`.
final class SqliteLendingHistory implements LendingHistory {
  SqliteLendingHistory(this._db, {this._clock = const SystemClock()}) {
    _prune();
  }

  static const Duration keepFor = Duration(days: 90);

  /// Against an agent that asks all day long.
  static const int maxEntries = 20000;

  final LendingDb _db;
  final Clock _clock;
  final StreamController<LendingEntry> _added = StreamController.broadcast();
  int _sincePruned = 0;

  @override
  Stream<LendingEntry> get added => _added.stream;

  /// The texts of [request] must be fit to be shown.
  void add(LendingRequest request, LendingOutcome outcome, {String? problem}) {
    if (++_sincePruned >= 200) _prune();
    final at = _clock.now();
    _db.run(
      'INSERT INTO history(at, machine_id, agent_id, action, detail, '
      'from_time, to_time, chat_id, outcome, problem) '
      'VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        at.millisecondsSinceEpoch,
        request.borrower.machineId,
        request.borrower.agentId,
        request.action.name,
        request.detail,
        request.from?.millisecondsSinceEpoch,
        request.to?.millisecondsSinceEpoch,
        request.chatId,
        outcome.name,
        problem,
      ],
    );
    if (_added.isClosed) return;
    _added.add(
      LendingEntry(
        id: _db.lastId,
        at: at,
        request: request,
        outcome: outcome,
        problem: problem,
      ),
    );
  }

  void _prune() {
    _sincePruned = 0;
    _db
      ..run('DELETE FROM history WHERE at < ?', [
        _clock.now().subtract(keepFor).millisecondsSinceEpoch,
      ])
      ..run(
        'DELETE FROM history WHERE id <= '
        '(SELECT max(id) FROM history) - $maxEntries',
      );
  }

  @override
  Future<List<LendingEntry>> read({
    String? machineId,
    String? agentId,
    int? before,
    int limit = 50,
  }) async {
    final conditions = {
      'machine_id = ?': ?machineId,
      'agent_id = ?': ?agentId,
      'id < ?': ?before,
      'at >= ?': _clock.now().subtract(keepFor).millisecondsSinceEpoch,
    };
    final rows = _db.select(
      'SELECT * FROM history WHERE ${conditions.keys.join(' AND ')} '
      'ORDER BY id DESC LIMIT ?',
      [...conditions.values, limit.clamp(1, 500)],
    );
    return [for (final row in rows) ?_entry(row)];
  }

  /// Null for what a newer version has written.
  static LendingEntry? _entry(Row row) {
    final action = LentAction.values.asNameMap()[row['action']];
    final outcome = LendingOutcome.values.asNameMap()[row['outcome']];
    if (action == null || outcome == null) return null;
    DateTime? time(String column) => switch (row[column]) {
      final int millis => DateTime.fromMillisecondsSinceEpoch(
        millis,
        isUtc: true,
      ),
      _ => null,
    };
    return LendingEntry(
      id: row['id'] as int,
      at: time('at')!,
      request: LendingRequest(
        borrower: Borrower(
          row['machine_id'] as String,
          row['agent_id'] as String?,
        ),
        action: action,
        detail: row['detail'] as String?,
        from: time('from_time'),
        to: time('to_time'),
        chatId: row['chat_id'] as String?,
      ),
      outcome: outcome,
      problem: row['problem'] as String?,
    );
  }

  @override
  Future<void> clear({String? machineId}) async {
    if (machineId == null) {
      _db.run('DELETE FROM history');
    } else {
      _db.run('DELETE FROM history WHERE machine_id = ?', [machineId]);
    }
  }

  void close() => unawaited(_added.close());
}
