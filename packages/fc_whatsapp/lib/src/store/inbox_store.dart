import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart' show Row;

import '../crypto/primitives.dart' show CryptoFailure;
import '../wire/address.dart';
import 'whatsapp_db.dart';

final Logger _log = Logger('fc.whatsapp.store');

/// A message that was decrypted and not yet handed over.
@immutable
final class InboxEntry {
  const InboxEntry({
    required this.chat,
    required this.sender,
    required this.id,
    required this.at,
    required this.data,
  });

  final WaAddress chat;

  /// With the device.
  final WaAddress sender;
  final String id;
  final DateTime at;

  /// The message and what else has to survive, in a form that the caller knows.
  final Uint8List data;
}

/// Messages between their decryption, which works only once, and the moment when
/// somebody else has them stored.
final class InboxStore {
  InboxStore(this._db);

  /// A copy of a picture comes soon after it, also among many others that waited.
  static const _mostWithFile = 1000;

  final WhatsAppDb _db;

  /// Call it in the transaction that decrypts the message. False when the message
  /// is here already.
  bool add(InboxEntry entry) =>
      _db.run(
        'INSERT OR IGNORE INTO inbox(chat, sender, id, at, sealed) '
        'VALUES (?, ?, ?, ?, ?)',
        [
          ..._keyOf(entry),
          entry.at.millisecondsSinceEpoch,
          _db.seal('inbox', _keyOf(entry).join(' '), entry.data),
        ],
      ) >
      0;

  /// Remembers that the message [id] is handed over with a file. Call it in the
  /// transaction that adds it.
  void noteFile(String id) => _db
    ..run('INSERT OR IGNORE INTO with_file(id) VALUES (?)', [id])
    ..run(
      'DELETE FROM with_file '
      'WHERE seq <= (SELECT max(seq) FROM with_file) - $_mostWithFile',
    );

  /// Whether the message [id] came here with a file, lately.
  bool hadFile(String id) =>
      _db.selectOne('SELECT 1 FROM with_file WHERE id = ?', [id]) != null;

  /// Everything that waits, in the order of its arrival. After a crash this is
  /// handed over first. [read] makes something of each.
  ///
  /// One that is damaged can never be read again. It goes, so that it does not
  /// keep back the others at every connection.
  List<T> waiting<T>(T Function(InboxEntry entry) read) {
    final waiting = <T>[];
    var damaged = 0;
    for (final row in _db.select('SELECT * FROM inbox ORDER BY seq')) {
      try {
        waiting.add(read(_entryOf(row)));
      } on Exception catch (error) {
        if (error is! FormatException && error is! CryptoFailure) rethrow;
        damaged++;
        _db.run('DELETE FROM inbox WHERE seq = ?', [row['seq']]);
      }
    }
    if (damaged > 0) _log.warning('$damaged stored messages are damaged');
    return waiting;
  }

  InboxEntry _entryOf(Row row) => InboxEntry(
    chat: WaAddress.parse(row['chat'] as String),
    sender: WaAddress.parse(row['sender'] as String),
    id: row['id'] as String,
    at: DateTime.fromMillisecondsSinceEpoch(row['at'] as int, isUtc: true),
    data: _db.unseal(
      'inbox',
      '${row['chat']} ${row['sender']} ${row['id']}',
      row['sealed'] as Uint8List,
    ),
  );

  /// Whether the message of [entry] still waits.
  bool contains(InboxEntry entry) =>
      _db.selectOne(
        'SELECT 1 FROM inbox WHERE chat = ? AND sender = ? AND id = ?',
        _keyOf(entry),
      ) !=
      null;

  /// Somebody else has it now.
  void remove(InboxEntry entry) => _db.run(
    'DELETE FROM inbox WHERE chat = ? AND sender = ? AND id = ?',
    _keyOf(entry),
  );

  static List<String> _keyOf(InboxEntry entry) => [
    entry.chat.jid,
    entry.sender.jid,
    entry.id,
  ];
}
