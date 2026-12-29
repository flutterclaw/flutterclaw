import 'dart:typed_data';

import '../wire/address.dart';
import 'session_store.dart';
import 'whatsapp_db.dart';

/// The keys with which each device writes to a group, and who has ours.
final class GroupKeyStore {
  GroupKeyStore(this._db);

  final WhatsAppDb _db;

  Uint8List? read(WaAddress group, WaAddress sender) {
    final row = _db.selectOne(
      'SELECT sealed FROM group_keys $_where',
      _keyOf(group, sender),
    );
    if (row == null) return null;
    return _db.unseal(
      'group_keys',
      _nameOf(group, sender),
      row['sealed'] as Uint8List,
    );
  }

  void write(WaAddress group, WaAddress sender, Uint8List record) => _db.run(
    'INSERT OR REPLACE INTO group_keys(chat, user, domain, device, sealed) '
    'VALUES (?, ?, ?, ?, ?)',
    [
      ..._keyOf(group, sender),
      _db.seal('group_keys', _nameOf(group, sender), record),
    ],
  );

  void delete(WaAddress group, WaAddress sender) =>
      _db.run('DELETE FROM group_keys $_where', _keyOf(group, sender));

  /// Every group and device for which there is a key of [person].
  List<(WaAddress group, WaAddress sender)> of(WaAddress person) => [
    for (final row in _db.select(
      'SELECT chat, domain, device FROM group_keys '
      'WHERE user = ? AND domain IN (?, ?)',
      [person.user, ...SessionStore.domainsOf(person)],
    ))
      (
        WaAddress.parse(row['chat'] as String),
        WaAddress(
          person.user,
          domain: SessionStore.domainOfCode(row['domain'] as int),
          device: row['device'] as int,
        ),
      ),
  ];

  /// Who can read what this device writes to [group].
  Set<WaAddress> holders(WaAddress group) => {
    for (final row in _db.select(
      'SELECT device FROM group_key_holders WHERE chat = ?',
      [group.jid],
    ))
      WaAddress.parse(row['device'] as String),
  };

  /// Remembers it after the server took the message that brought them the key.
  void addHolders(WaAddress group, Iterable<WaAddress> devices) =>
      _db.transaction(() {
        for (final device in devices) {
          _db.run(
            'INSERT OR IGNORE INTO group_key_holders(chat, device) '
            'VALUES (?, ?)',
            [group.jid, device.jid],
          );
        }
      });

  /// [device] gets the key again with the next message, because it asked for it.
  void removeHolder(WaAddress group, WaAddress device) => _db.run(
    'DELETE FROM group_key_holders WHERE chat = ? AND device = ?',
    [group.jid, device.jid],
  );

  void clearHolders(WaAddress group) =>
      _db.run('DELETE FROM group_key_holders WHERE chat = ?', [group.jid]);

  static const _where =
      'WHERE chat = ? AND user = ? AND domain = ? AND device = ?';

  static String _nameOf(WaAddress group, WaAddress sender) =>
      '${group.jid} ${sender.jid}';

  static List<Object> _keyOf(WaAddress group, WaAddress sender) => [
    group.jid,
    sender.user,
    SessionStore.codeOf(sender),
    sender.device,
  ];
}
