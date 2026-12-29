import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../proto/proto_reader.dart';
import '../proto/proto_writer.dart';
import '../wire/address.dart';
import 'whatsapp_db.dart';

/// A message of this device.
@immutable
final class SentMessage {
  const SentMessage({
    required this.id,
    required this.chat,
    required this.at,
    required this.message,
    required this.recipients,
  });

  final String id;
  final WaAddress chat;
  final DateTime at;

  /// The `Message`, not encrypted and without padding.
  final Uint8List message;

  /// The devices it went to. Nobody else may ask for it again.
  final Set<WaAddress> recipients;
}

/// What this device sent, for a device that could not read it and asks again.
final class SentStore {
  SentStore(this._db);

  /// For how long somebody can ask.
  static const keptFor = Duration(days: 14);

  final WhatsAppDb _db;

  /// Stores a message before it leaves, in place of the one with the same id.
  /// Forgets those that are too old at the same time.
  void write(SentMessage sent) => _db.transaction(() {
    final data = ProtoWriter()
      ..bytes(1, sent.message)
      ..texts(2, sent.recipients.map((device) => device.jid));
    _db
      ..run(
        'INSERT OR REPLACE INTO sent(id, chat, at, sealed) VALUES (?, ?, ?, ?)',
        [
          sent.id,
          sent.chat.jid,
          sent.at.millisecondsSinceEpoch,
          _db.seal('sent', sent.id, data.toBytes()),
        ],
      )
      ..run('DELETE FROM sent WHERE at < ?', [
        sent.at.subtract(keptFor).millisecondsSinceEpoch,
      ]);
  });

  SentMessage? find(String id) {
    final row = _db.selectOne('SELECT * FROM sent WHERE id = ?', [id]);
    if (row == null) return null;
    final reader = ProtoReader(
      _db.unseal('sent', id, row['sealed'] as Uint8List),
    );
    var message = Uint8List(0);
    final recipients = <WaAddress>{};
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          message = reader.bytes();
        case 2:
          recipients.add(WaAddress.parse(reader.text()));
      }
    }
    return SentMessage(
      id: id,
      chat: WaAddress.parse(row['chat'] as String),
      at: DateTime.fromMillisecondsSinceEpoch(row['at'] as int, isUtc: true),
      message: message,
      recipients: recipients,
    );
  }

  /// Whether this device wrote the message [id].
  bool contains(String id) =>
      _db.selectOne('SELECT 1 FROM sent WHERE id = ?', [id]) != null;
}
