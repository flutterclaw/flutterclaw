import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' show DeviceJournal, JournalEntry;

import 'borrower.dart';
import 'lending_db.dart';
import 'sqlite_lending_book.dart';
import 'sqlite_lending_history.dart';

/// Everything about lending that is kept on disk, in one small file.
///
/// A damaged file is set aside when it is opened, and then nothing is lent. One
/// instance per file; the app closes it at the end.
final class LendingStore {
  LendingStore._(this._db, this._clock)
    : book = SqliteLendingBook(_db),
      history = SqliteLendingHistory(_db, clock: _clock);

  factory LendingStore.open(String path, {Clock clock = const SystemClock()}) =>
      LendingStore._(LendingDb.open(path), clock);

  factory LendingStore.memory({Clock clock = const SystemClock()}) =>
      LendingStore._(LendingDb.memory(), clock);

  final LendingDb _db;
  final Clock _clock;
  final SqliteLendingBook book;
  final SqliteLendingHistory history;

  /// Remembers which changes were made for which request of [machineId].
  DeviceJournal journalOf(String machineId) =>
      _SqliteJournal(_db, _clock, machineId);

  /// Agents a machine is known to have, whether or not the user has decided
  /// something about them.
  Set<String> knownAgentsOf(String machineId) => {
    for (final row in _db.select(
      'SELECT agent_id FROM agents WHERE machine_id = ?',
      [machineId],
    ))
      row['agent_id'] as String,
  };

  void setKnownAgents(String machineId, Set<String> agents) =>
      _db.transaction(() {
        _db.run('DELETE FROM agents WHERE machine_id = ?', [machineId]);
        for (final agent in agents) {
          _db.run('INSERT INTO agents(machine_id, agent_id) VALUES(?, ?)', [
            machineId,
            agent,
          ]);
        }
      });

  void rememberAlarm(String id, Borrower owner) => _db.run(
    'INSERT OR REPLACE INTO alarms(id, machine_id, agent_id, at) '
    'VALUES(?, ?, ?, ?)',
    [id, owner.machineId, owner.agentId, _clock.now().millisecondsSinceEpoch],
  );

  Set<String> alarmsOf(Borrower owner) => {
    for (final row in _db.select(
      'SELECT id FROM alarms WHERE machine_id = ? AND agent_id IS ?',
      [owner.machineId, owner.agentId],
    ))
      row['id'] as String,
  };

  /// Forgets alarms of [owner] that are not among [existing] any more.
  void keepAlarms(Borrower owner, Set<String> existing) {
    for (final id in alarmsOf(owner).difference(existing)) {
      _db.run('DELETE FROM alarms WHERE id = ?', [id]);
    }
  }

  void close() {
    book.close();
    history.close();
    _db.close();
  }
}

final class _SqliteJournal implements DeviceJournal {
  const _SqliteJournal(this._db, this._clock, this._machineId);

  final LendingDb _db;
  final Clock _clock;
  final String _machineId;

  @override
  Future<JournalEntry?> find(String requestId) async {
    final row = _db.selectOne(
      'SELECT result FROM journal WHERE machine_id = ? AND request_id = ?',
      [_machineId, requestId],
    );
    if (row == null) return null;
    final result = row['result'] as String?;
    if (result == null) return const JournalEntry.begun();
    // What cannot be read any more was begun at least.
    final json = tryDecodeJsonObject(result);
    return json == null
        ? const JournalEntry.begun()
        : JournalEntry.finished(json);
  }

  @override
  Future<void> write(String requestId, JournalEntry entry) async {
    final now = _clock.now().millisecondsSinceEpoch;
    _db
      ..run('DELETE FROM journal WHERE at < ?', [
        // Twice as long as the server remembers, because clocks differ.
        now - DeviceJournal.keepFor.inMilliseconds * 2,
      ])
      ..run(
        'INSERT INTO journal(machine_id, request_id, at, result) '
        'VALUES(?, ?, ?, ?) ON CONFLICT(machine_id, request_id) '
        'DO UPDATE SET result = excluded.result',
        [
          _machineId,
          requestId,
          now,
          if (entry.result case final result?) jsonEncode(result) else null,
        ],
      );
  }
}
