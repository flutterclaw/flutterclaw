import 'dart:async';

import 'borrower.dart';
import 'lending_db.dart';
import 'lending_rules.dart';
import 'rules_codec.dart';

/// [LendingBook] in `lending.db`. All of it is in memory as well, because it is
/// asked at every request.
final class SqliteLendingBook implements LendingBook {
  SqliteLendingBook(this._db) {
    for (final row in _db.select('SELECT id, is_lent FROM machines')) {
      final id = row['id'] as String;
      _machines[id] = _Machine(isLent: row['is_lent'] == 1);
      if (row['is_lent'] == _isLeaving) _leaving.add(id);
    }
    for (final row in _db.select(
      'SELECT machine_id, agent_id, rules FROM rules',
    )) {
      _machines[row['machine_id'] as String]?.rules[row['agent_id'] as String] =
          decodeRules(row['rules'] as String);
    }
  }

  /// Stands for the machine itself, whose rules hold for agents without rules
  /// of their own. No agent has an empty name.
  static const String _machineItself = '';

  /// In `machines.is_lent`, besides 0 and 1.
  static const int _isLeaving = -1;

  final LendingDb _db;
  final Map<String, _Machine> _machines = {};
  final Set<String> _leaving = {};
  final StreamController<String> _changes = StreamController.broadcast(
    sync: true,
  );

  @override
  bool isLent(String machineId) => _machines[machineId]?.isLent ?? false;

  @override
  Future<void> lend(String machineId) async {
    final known = _machines[machineId];
    if (known?.isLent ?? false) return;
    final hasRules = known?.rules.containsKey(_machineItself) ?? false;
    _db.transaction(() {
      _db.run(
        'INSERT INTO machines(id, is_lent) VALUES(?, 1) '
        'ON CONFLICT(id) DO UPDATE SET is_lent = 1',
        [machineId],
      );
      if (!hasRules) {
        _store(machineId, _machineItself, LendingRules.initial);
      }
    });
    final machine = _machines[machineId] ??= _Machine(isLent: true);
    machine.isLent = true;
    machine.rules.putIfAbsent(_machineItself, () => LendingRules.initial);
    _tell(machineId);
  }

  @override
  Future<void> takeBack(String machineId) async {
    final machine = _machines[machineId];
    if (machine == null || !machine.isLent) return;
    // First in memory: it ends even if the disk is full.
    machine.isLent = false;
    _tell(machineId);
    _db.run('UPDATE machines SET is_lent = 0 WHERE id = ?', [machineId]);
  }

  @override
  LendingRules rulesOf(Borrower borrower) {
    final rules = _machines[borrower.machineId]?.rules;
    return rules?[borrower.agentId ?? _machineItself] ??
        rules?[_machineItself] ??
        const LendingRules();
  }

  @override
  Set<String> agentsOf(String machineId) => {
    ...?_machines[machineId]?.rules.keys.where((id) => id != _machineItself),
  };

  @override
  Future<void> setRules(Borrower borrower, LendingRules rules) async {
    final machineId = borrower.machineId;
    final agentId = borrower.agentId ?? _machineItself;
    // A copy, so that nobody changes a decision without us.
    final copy = decodeRules(encodeRules(rules));
    final machine = _machines[machineId] ??= _Machine(isLent: false);
    final before = machine.rules[agentId];
    machine.rules[agentId] = copy;
    try {
      _db.transaction(() {
        _db.run('INSERT OR IGNORE INTO machines(id, is_lent) VALUES(?, 0)', [
          machineId,
        ]);
        _store(machineId, agentId, copy);
      });
    } on Exception {
      // What cannot be remembered must not allow anything new either. The user
      // is told and can repeat it.
      machine.rules[agentId] = _stricter(before ?? const LendingRules(), copy);
      _tell(machineId);
      rethrow;
    }
    _tell(machineId);
  }

  void _store(String machineId, String agentId, LendingRules rules) => _db.run(
    'INSERT OR REPLACE INTO rules(machine_id, agent_id, rules) VALUES(?, ?, ?)',
    [machineId, agentId, encodeRules(rules)],
  );

  static LendingRules _stricter(LendingRules a, LendingRules b) {
    Access min(Access x, Access y) => x.index < y.index ? x : y;
    return LendingRules(
      abilities: {
        for (final ability in a.abilities.keys)
          ability: AbilityAccess(
            look: min(a[ability].look, b[ability].look),
            change: min(a[ability].change, b[ability].change),
          ),
      },
      scope: LendingScope(
        calendarIds: a.scope.calendarIds == null || b.scope.calendarIds == null
            ? a.scope.calendarIds ?? b.scope.calendarIds
            : a.scope.calendarIds!.intersection(b.scope.calendarIds!),
        contactFields: a.scope.contactFields.intersection(
          b.scope.contactFields,
        ),
        healthMetrics: a.scope.healthMetrics.intersection(
          b.scope.healthMetrics,
        ),
        isPlacePrecise: a.scope.isPlacePrecise && b.scope.isPlacePrecise,
      ),
    );
  }

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Set<String> get leaving => Set.of(_leaving);

  @override
  Future<void> beginToForget(String machineId) async {
    // First in memory, as in [takeBack].
    _leaving.add(machineId);
    _machines.remove(machineId);
    _tell(machineId);
    _db.run(
      'INSERT INTO machines(id, is_lent) VALUES(?, $_isLeaving) '
      'ON CONFLICT(id) DO UPDATE SET is_lent = excluded.is_lent',
      [machineId],
    );
  }

  @override
  Future<void> forget(String machineId) async {
    _leaving.remove(machineId);
    _machines.remove(machineId);
    _tell(machineId);
    _db.transaction(() {
      _db.run('DELETE FROM machines WHERE id = ?', [machineId]);
      for (final table in const [
        'rules',
        'history',
        'journal',
        'alarms',
        'agents',
      ]) {
        _db.run('DELETE FROM $table WHERE machine_id = ?', [machineId]);
      }
    });
  }

  void _tell(String machineId) {
    if (!_changes.isClosed) _changes.add(machineId);
  }

  void close() => unawaited(_changes.close());
}

final class _Machine {
  _Machine({required this.isLent});

  bool isLent;
  final Map<String, LendingRules> rules = {};
}
