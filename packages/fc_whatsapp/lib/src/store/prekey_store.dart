import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import 'whatsapp_db.dart';

/// A key that somebody uses once, to write to this device for the first time.
@immutable
final class PreKey {
  const PreKey(this.id, this.pair);

  final int id;
  final CurveKeyPair pair;
}

/// A key that everybody uses who writes for the first time, signed by the
/// identity of this device, and renewed from time to time.
@immutable
final class SignedPreKey {
  const SignedPreKey({
    required this.id,
    required this.pair,
    required this.signature,
    required this.createdAt,
  });

  factory SignedPreKey.create(int id, CurveKeyPair identity, DateTime now) {
    final pair = CurveKeyPair.generate();
    return SignedPreKey(
      id: id,
      pair: pair,
      signature: xeddsaSign(identity.privateKey, toSignalKey(pair.publicKey)),
      createdAt: now,
    );
  }

  final int id;
  final CurveKeyPair pair;
  final Uint8List signature;
  final DateTime createdAt;
}

/// The keys of this device that wait at the server for whoever writes first.
final class PreKeyStore {
  PreKeyStore(this._db);

  /// Ids have 24 bits.
  static const maxId = 0xffffff;

  /// How many signed ones stay. A message can wait at the server for a month, and
  /// comes with the key that was valid then.
  static const _signedToKeep = 3;

  /// How many keys for one device alone stay. Whoever sends nonsense gets several
  /// for each message, and never uses them.
  static const mostGiven = 500;

  /// The values of `is_uploaded`.
  static const _isHere = 0;
  static const _isAtServer = 1;
  static const _isGiven = 2;

  static const _nextId = 'next prekey';
  static const _nextSignedId = 'next signed prekey';

  final WhatsAppDb _db;

  /// [count] keys to send to the server, oldest first: those it does not have yet,
  /// and new ones. They are stored before this returns. Call [markUploaded] when
  /// the server took them.
  ///
  /// To make many in several steps, give the id of the last one [after] which to go
  /// on.
  List<PreKey> toUpload(int count, {int after = 0}) => _db.transaction(() {
    final keys = [
      for (final row in _db.select(
        'SELECT id, sealed FROM prekeys WHERE is_uploaded = 0 AND id > ? '
        'ORDER BY id LIMIT ?',
        [after, count],
      ))
        PreKey(row['id'] as int, _pair('prekeys', row['id'], row['sealed'])),
    ];
    // An id is never given twice while anybody may still have the old key, so
    // the next one does not follow from the keys that are left.
    var next = _db.facts.readNumber(_nextId) ?? 1;
    while (keys.length < count) {
      final key = PreKey(next, CurveKeyPair.generate());
      add(key);
      keys.add(key);
      next = next == maxId ? 1 : next + 1;
    }
    _db.facts.writeNumber(_nextId, next);
    return keys;
  });

  /// A key for one device alone, which this one sends to it directly. The server
  /// never gets it, so that nobody else can take it.
  PreKey forOneDevice() => _db.transaction(() {
    final id = _db.facts.readNumber(_nextId) ?? 1;
    final key = PreKey(id, CurveKeyPair.generate());
    _write(key, _isGiven);
    _db
      ..run(
        'DELETE FROM prekeys WHERE is_uploaded = ? AND id NOT IN '
        '(SELECT id FROM prekeys WHERE is_uploaded = ? '
        'ORDER BY id DESC LIMIT ?)',
        [_isGiven, _isGiven, mostGiven],
      )
      ..facts.writeNumber(_nextId, id == maxId ? 1 : id + 1);
    return key;
  });

  void markUploaded(Iterable<int> ids) => _db.transaction(() {
    for (final id in ids) {
      _db.run('UPDATE prekeys SET is_uploaded = 1 WHERE id = ?', [id]);
    }
  });

  /// Stores a key that already exists, such as one of version 1.
  void add(PreKey key, {bool isUploaded = false}) =>
      _write(key, isUploaded ? _isAtServer : _isHere);

  void _write(PreKey key, int place) => _db.run(
    'INSERT OR REPLACE INTO prekeys(id, sealed, is_uploaded) VALUES (?, ?, ?)',
    [key.id, _db.seal('prekeys', key.id, key.pair.privateKey), place],
  );

  /// Makes sure that new ids begin at [id] or later.
  void skipIdsBelow(int id) {
    if (id > (_db.facts.readNumber(_nextId) ?? 1)) {
      _db.facts.writeNumber(_nextId, id);
    }
  }

  CurveKeyPair? find(int id) {
    final row = _db.selectOne('SELECT sealed FROM prekeys WHERE id = ?', [id]);
    return row == null ? null : _pair('prekeys', id, row['sealed']);
  }

  /// Forgets a key that somebody used.
  void remove(int id) => _db.run('DELETE FROM prekeys WHERE id = ?', [id]);

  /// The signed key that the server has, and before the first upload the one that
  /// it should get. It is made when there is none.
  SignedPreKey signed(CurveKeyPair identity, DateTime now) =>
      _newestSigned() ?? newSigned(identity, now);

  /// Makes and stores another signed key. It becomes the present one with
  /// [markSignedUploaded].
  SignedPreKey newSigned(CurveKeyPair identity, DateTime now) =>
      _db.transaction(() {
        final id = _db.facts.readNumber(_nextSignedId) ?? 1;
        final key = SignedPreKey.create(id, identity, now);
        addSigned(key);
        return key;
      });

  void addSigned(SignedPreKey key, {bool isUploaded = false}) =>
      _db.transaction(() {
        _db.run(
          'INSERT OR REPLACE INTO signed_prekeys '
          '(id, sealed, signature, created_at, is_uploaded) '
          'VALUES (?, ?, ?, ?, ?)',
          [
            key.id,
            _db.seal('signed_prekeys', key.id, key.pair.privateKey),
            key.signature,
            key.createdAt.millisecondsSinceEpoch,
            isUploaded ? 1 : 0,
          ],
        );
        _db.facts.writeNumber(_nextSignedId, key.id >= maxId ? 1 : key.id + 1);
      });

  /// The server has the key [id]. Old ones that nobody uses any more go.
  void markSignedUploaded(int id) => _db.transaction(() {
    _db
      ..run('UPDATE signed_prekeys SET is_uploaded = 1 WHERE id = ?', [id])
      ..run(
        'DELETE FROM signed_prekeys WHERE id NOT IN '
        '(SELECT id FROM signed_prekeys ORDER BY created_at DESC LIMIT ?)',
        [_signedToKeep],
      );
  });

  CurveKeyPair? findSigned(int id) {
    final row = _db.selectOne(
      'SELECT sealed FROM signed_prekeys WHERE id = ?',
      [id],
    );
    return row == null ? null : _pair('signed_prekeys', id, row['sealed']);
  }

  SignedPreKey? _newestSigned() {
    final row = _db.selectOne(
      'SELECT * FROM signed_prekeys '
      'ORDER BY is_uploaded DESC, created_at DESC LIMIT 1',
    );
    if (row == null) return null;
    return SignedPreKey(
      id: row['id'] as int,
      pair: _pair('signed_prekeys', row['id'], row['sealed']),
      signature: row['signature'] as Uint8List,
      createdAt: _time(row['created_at']),
    );
  }

  static DateTime _time(Object? value) =>
      DateTime.fromMillisecondsSinceEpoch(value! as int, isUtc: true);

  CurveKeyPair _pair(String table, Object? id, Object? sealed) =>
      CurveKeyPair.fromPrivate(_db.unseal(table, id!, sealed! as Uint8List));
}
