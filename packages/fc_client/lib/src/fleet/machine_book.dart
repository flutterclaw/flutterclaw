import '../api/machine.dart';
import '../ports/managed_machine.dart';
import '../store/client_db.dart';

/// Where a machine is between "somebody signs in" and "everything is deleted".
enum Membership { joining, known, leaving }

/// The list of machines on disk.
final class MachineBook {
  const MachineBook(this._db);

  final ClientDb _db;

  /// In the order the user chose; new ones are at the end.
  List<(MachineRecord, Membership)> read() => [
    for (final row in _db.select('SELECT * FROM machines ORDER BY position'))
      if (MachineKind.values.asNameMap()[row['kind']] case final kind?)
        (
          MachineRecord(
            id: row['id'] as String,
            kind: kind,
            address: row['address'] as String,
            name: row['name'] as String?,
            keyId: row['key_id'] as String?,
            addedAt: DateTime.fromMicrosecondsSinceEpoch(
              row['added_at'] as int,
              isUtc: true,
            ),
          ),
          // Whatever cannot be read is kept.
          Membership.values.asNameMap()[row['state']] ?? Membership.known,
        ),
  ];

  /// Whether [machineId] is on the list, and not only to be removed from it.
  bool has(String machineId) =>
      _db.selectOne('SELECT 1 FROM machines WHERE id = ? AND state != ?', [
        machineId,
        Membership.leaving.name,
      ]) !=
      null;

  void write(MachineRecord record, Membership membership) => _db.durable(
    () => _db.run(
      'INSERT INTO machines(id, kind, address, name, added_at, position, '
      'state) VALUES(?1, ?2, ?3, ?4, ?5, '
      '(SELECT coalesce(max(position), 0) + 1 FROM machines), ?6) '
      'ON CONFLICT(id) DO UPDATE SET name = ?4, state = ?6',
      [
        record.id,
        record.kind.name,
        record.address,
        record.name,
        record.addedAt.microsecondsSinceEpoch,
        membership.name,
      ],
    ),
  );

  /// Keeps where [record] is now, and with which keys. Those of the machine
  /// [joined] are its own from now on, if that is given.
  void move(MachineRecord record, {String? joined}) => _db.durable(() {
    _db.run('UPDATE machines SET address = ?, key_id = ? WHERE id = ?', [
      record.address,
      record.keyId,
      record.id,
    ]);
    if (joined != null) {
      _db.run('DELETE FROM machines WHERE id = ?', [joined]);
    }
  });

  void arrange(Iterable<String> machineIds) => _db.durable(() {
    for (final (index, id) in machineIds.indexed) {
      _db.run('UPDATE machines SET position = ? WHERE id = ?', [index + 1, id]);
    }
  });

  /// Owners of keys that belong to no machine, because the app ended while a
  /// machine got other ones.
  List<String> strayKeys() => [
    for (final row in _db.select(
      'SELECT DISTINCT machine_id FROM machine_keys WHERE machine_id NOT IN '
      '(SELECT coalesce(key_id, id) FROM machines)',
    ))
      row['machine_id'] as String,
  ];

  void delete(String machineId) => _db.erase(
    () => _db.run('DELETE FROM machines WHERE id = ?', [machineId]),
  );
}
