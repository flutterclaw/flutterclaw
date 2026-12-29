import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../wire/address.dart';
import 'whatsapp_db.dart';

/// The devices of a person, as the server said at [at].
@immutable
final class KnownDevices {
  const KnownDevices(this.devices, this.at);

  final List<int> devices;
  final DateTime at;
}

/// What lets this account write to somebody without being taken for a stranger.
@immutable
final class TrustToken {
  const TrustToken({required this.at, this.token, this.issuedAt});

  /// What the other side gave. Null when only this side gave one.
  final Uint8List? token;

  /// When the other side gave it.
  final DateTime at;

  /// When this side last gave one.
  final DateTime? issuedAt;
}

/// What the server told about people and groups.
///
/// A person is meant here, so the device of an address does not count.
final class PeopleStore {
  PeopleStore(this._db);

  final WhatsAppDb _db;

  /// The LID of a number. Hosted devices stay in their own domain, and the device
  /// stays the same. Null when it is not known, and for any other address.
  WaAddress? lidOf(WaAddress address) => _other(
    address,
    isFrom: address.isPhone,
    sql: 'SELECT lid FROM lid_map WHERE number = ?',
    plain: WaDomain.lid,
    hosted: WaDomain.hostedLid,
  );

  /// The number of a LID.
  WaAddress? numberOf(WaAddress address) => _other(
    address,
    isFrom: address.isLid,
    sql: 'SELECT number FROM lid_map WHERE lid = ?',
    plain: WaDomain.phone,
    hosted: WaDomain.hosted,
  );

  /// The address under which everything about a person is kept: the LID if it is
  /// known, else the address as it is.
  WaAddress mainOf(WaAddress address) => lidOf(address) ?? address;

  /// Stores that both are one person, in place of what was known about either.
  /// Gives whether that is new.
  ///
  /// Use `SignalSessions.learnPair`, which also moves what belongs to them.
  bool writePair(WaAddress number, WaAddress lid) {
    if (!number.isPhone || !lid.isLid) {
      throw ArgumentError('A pair is a number and a LID');
    }
    if (lidOf(number)?.user == lid.user) return false;
    _db.run('INSERT OR REPLACE INTO lid_map(number, lid) VALUES (?, ?)', [
      number.user,
      lid.user,
    ]);
    return true;
  }

  KnownDevices? devices(WaAddress person) {
    final row = _db.selectOne('SELECT list, at FROM devices WHERE person = ?', [
      person.bare.jid,
    ]);
    if (row == null) return null;
    final list = row['list'] as String;
    return KnownDevices([
      if (list.isNotEmpty) ...list.split(',').map(int.parse),
    ], _time(row['at'])!);
  }

  void writeDevices(WaAddress person, Iterable<int> devices, DateTime at) =>
      _db.run(
        'INSERT OR REPLACE INTO devices(person, list, at) VALUES (?, ?, ?)',
        [person.bare.jid, devices.join(','), at.millisecondsSinceEpoch],
      );

  void forgetDevices(WaAddress person) =>
      _db.run('DELETE FROM devices WHERE person = ?', [person.bare.jid]);

  TrustToken? trustToken(WaAddress person) {
    final id = person.bare.jid;
    final row = _db.selectOne('SELECT * FROM trust_tokens WHERE person = ?', [
      id,
    ]);
    if (row == null) return null;
    final sealed = row['sealed'] as Uint8List?;
    return TrustToken(
      token: sealed == null ? null : _db.unseal('trust_tokens', id, sealed),
      at: _time(row['at'])!,
      issuedAt: _time(row['issued_at']),
    );
  }

  void writeTrustToken(WaAddress person, TrustToken token) {
    final id = person.bare.jid;
    _db.run(
      'INSERT OR REPLACE INTO trust_tokens(person, sealed, at, issued_at) '
      'VALUES (?, ?, ?, ?)',
      [
        id,
        switch (token.token) {
          null => null,
          final bytes => _db.seal('trust_tokens', id, bytes),
        },
        token.at.millisecondsSinceEpoch,
        token.issuedAt?.millisecondsSinceEpoch,
      ],
    );
  }

  /// What is known about a group, and since when. The text is whatever
  /// [writeGroup] got.
  (String data, DateTime at)? group(WaAddress id) {
    final row = _db.selectOne('SELECT * FROM groups WHERE id = ?', [id.jid]);
    return row == null ? null : (_groupData(row), _time(row['at'])!);
  }

  Map<WaAddress, String> groups() => {
    for (final row in _db.select('SELECT * FROM groups ORDER BY id'))
      WaAddress.parse(row['id'] as String): _groupData(row),
  };

  void writeGroup(WaAddress id, String data, DateTime at) => _db.run(
    'INSERT OR REPLACE INTO groups(id, sealed, at) VALUES (?, ?, ?)',
    [
      id.jid,
      _db.seal('groups', id.jid, utf8.encode(data)),
      at.millisecondsSinceEpoch,
    ],
  );

  void forgetGroup(WaAddress id) =>
      _db.run('DELETE FROM groups WHERE id = ?', [id.jid]);

  String _groupData(Map<String, Object?> row) => utf8.decode(
    _db.unseal('groups', row['id']!, row['sealed']! as Uint8List),
  );

  WaAddress? _other(
    WaAddress address, {
    required bool isFrom,
    required String sql,
    required WaDomain plain,
    required WaDomain hosted,
  }) {
    if (!isFrom) return null;
    final row = _db.selectOne(sql, [address.user]);
    if (row == null) return null;
    final isHosted =
        address.domain == WaDomain.hosted ||
        address.domain == WaDomain.hostedLid;
    return WaAddress(
      row.columnAt(0) as String,
      domain: isHosted ? hosted : plain,
      device: address.device,
    );
  }

  static DateTime? _time(Object? value) => value == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(value as int, isUtc: true);
}
