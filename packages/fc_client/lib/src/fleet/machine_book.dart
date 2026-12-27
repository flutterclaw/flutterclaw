import '../api/machine.dart';
import '../ports/managed_machine.dart';
import '../store/client_db.dart';

/// Where a machine is between "somebody signs in" and "everything is deleted".
enum Membership { joining, known, leaving }

/// The list of machines on disk.
final class MachineBook {
  const MachineBook(this._db);

  final ClientDb _db;

  /// In the order in which they were added.
  List<(MachineRecord, Membership)> read() => [
    for (final row in _db.select('SELECT * FROM machines ORDER BY position'))
      if (MachineKind.values.asNameMap()[row['kind']] case final kind?)
        (
          MachineRecord(
            id: row['id'] as String,
            kind: kind,
            address: row['address'] as String,
            name: row['name'] as String?,
            addedAt: DateTime.fromMicrosecondsSinceEpoch(
              row['added_at'] as int,
              isUtc: true,
            ),
          ),
          // Whatever cannot be read is kept.
          Membership.values.asNameMap()[row['state']] ?? Membership.known,
        ),
  ];

  void write(MachineRecord record, Membership membership) => _db.durable(
    () => _db.run(
      'INSERT INTO machines VALUES(?1, ?2, ?3, ?4, ?5, '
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

  void delete(String machineId) => _db.erase(
    () => _db.run('DELETE FROM machines WHERE id = ?', [machineId]),
  );
}
