import 'dart:typed_data';

import '../wire/address.dart';
import 'whatsapp_db.dart';

/// The state of the encryption with each device, and the key by which each device
/// is known.
///
/// It takes an address as it is. `SignalSessions` finds out which of the two
/// addresses of a person counts.
final class SessionStore {
  SessionStore(this._db);

  final WhatsAppDb _db;

  Uint8List? read(WaAddress address) {
    final row = _db.selectOne(
      'SELECT sealed FROM sessions $_where',
      _keyOf(address),
    );
    if (row == null) return null;
    return _db.unseal('sessions', address.jid, row['sealed'] as Uint8List);
  }

  void write(WaAddress address, Uint8List record) => _db.run(
    'INSERT OR REPLACE INTO sessions(user, domain, device, sealed) '
    'VALUES (?, ?, ?, ?)',
    [..._keyOf(address), _db.seal('sessions', address.jid, record)],
  );

  void delete(WaAddress address) =>
      _db.run('DELETE FROM sessions $_where', _keyOf(address));

  bool contains(WaAddress address) =>
      _db.selectOne('SELECT 1 FROM sessions $_where', _keyOf(address)) != null;

  /// The devices of a person for which there is a session or an identity.
  List<WaAddress> devicesOf(WaAddress person) => [
    for (final row in _db.select(
      'SELECT domain, device FROM sessions WHERE user = ?1 AND domain IN (?2, ?3)'
      ' UNION SELECT domain, device FROM identities'
      ' WHERE user = ?1 AND domain IN (?2, ?3)',
      [person.user, ...domainsOf(person)],
    ))
      WaAddress(
        person.user,
        domain: domainOfCode(row['domain'] as int),
        device: row['device'] as int,
      ),
  ];

  /// 32 bytes, or null for a device that nobody met yet.
  Uint8List? identity(WaAddress address) =>
      _db.selectOne(
            'SELECT key FROM identities $_where',
            _keyOf(address),
          )?['key']
          as Uint8List?;

  void writeIdentity(WaAddress address, Uint8List key) => _db.run(
    'INSERT OR REPLACE INTO identities(user, domain, device, key) '
    'VALUES (?, ?, ?, ?)',
    [..._keyOf(address), key],
  );

  void deleteIdentity(WaAddress address) =>
      _db.run('DELETE FROM identities $_where', _keyOf(address));

  static const _where = 'WHERE user = ? AND domain = ? AND device = ?';

  static List<Object> _keyOf(WaAddress address) => [
    address.user,
    codeOf(address),
    address.device,
  ];

  /// Throws for a group, which has no sessions.
  static int codeOf(WaAddress address) =>
      address.domain.code ??
      (throw ArgumentError.value(address, 'address', 'is no person'));

  static WaDomain domainOfCode(int code) =>
      WaDomain.values.firstWhere((domain) => domain.code == code);

  /// The two domains in which the devices of [person] are.
  static List<int> domainsOf(WaAddress person) => person.isLid
      ? [WaDomain.lid.code!, WaDomain.hostedLid.code!]
      : [WaDomain.phone.code!, WaDomain.hosted.code!];
}
