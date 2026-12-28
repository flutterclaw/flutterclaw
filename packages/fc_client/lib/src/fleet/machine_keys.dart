import 'package:logging/logging.dart';

import '../ports/key_store.dart';
import '../store/client_db.dart';

final Logger _log = Logger('fc.client.fleet');

/// The part of the keychain that belongs to one machine.
///
/// The names of its entries are written down, because a keychain cannot be
/// searched for what has to be deleted with the machine.
final class MachineKeys implements KeyStore {
  MachineKeys(this._store, this._db, this._machineId);

  final KeyStore _store;
  final ClientDb _db;
  final String _machineId;
  bool _isForgotten = false;

  String _entry(String name) => 'machine.$_machineId.$name';

  @override
  Future<String?> read(String name) async =>
      _isForgotten ? null : _store.read(_entry(name));

  @override
  Future<void> write(String name, String value) async {
    if (_isForgotten) return;
    // A sign-in that is renewed while the app ends still has to be kept. Its
    // name is known already.
    if (!_db.isClosed) {
      _db.run('INSERT OR IGNORE INTO machine_keys VALUES(?, ?)', [
        _machineId,
        name,
      ]);
    }
    await _store.write(_entry(name), value);
    // A sign-in can be renewed at the moment when the machine is removed.
    if (_isForgotten) await _store.delete(_entry(name));
  }

  @override
  Future<void> delete(String name) async {
    if (_isForgotten) return;
    await _store.delete(_entry(name));
    if (_db.isClosed) return;
    _db.run('DELETE FROM machine_keys WHERE machine_id = ? AND name = ?', [
      _machineId,
      name,
    ]);
  }

  /// Copies those entries of [from] that are missing here.
  Future<void> takeMissing(MachineKeys from) async {
    for (final row in _db.select(
      'SELECT name FROM machine_keys WHERE machine_id = ?',
      [from._machineId],
    )) {
      final name = row.columnAt(0) as String;
      if (await read(name) != null) continue;
      if (await from.read(name) case final value?) await write(name, value);
    }
  }

  /// Deletes all entries. False if the keychain did not allow it, so that it
  /// has to be tried again.
  Future<bool> forget() async {
    _isForgotten = true;
    final rows = _db.select(
      'SELECT name FROM machine_keys WHERE machine_id = ?',
      [_machineId],
    );
    var isDone = true;
    for (final row in rows) {
      try {
        await _store.delete(_entry(row.columnAt(0) as String));
      } on Exception catch (error) {
        _log.warning('Cannot delete a key: ${error.runtimeType}');
        isDone = false;
      }
    }
    if (isDone && !_db.isClosed) {
      _db.run('DELETE FROM machine_keys WHERE machine_id = ?', [_machineId]);
    }
    return isDone;
  }
}
