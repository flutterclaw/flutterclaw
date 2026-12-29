import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/trouble.dart';
import '../store/client_db.dart';
import '../store/kept_files.dart';
import 'parcel.dart';

/// The outbox on disk. What a method wrote is safe when it returns.
final class OutboxStore {
  const OutboxStore(this._db, this._files);

  final ClientDb _db;
  final KeptFiles _files;

  /// Chats that began here a long time ago are only known by their real id.
  static const Duration _rememberBirths = Duration(days: 30);

  List<Birth> births(DateTime now) {
    _db.run(
      'DELETE FROM births WHERE created_at < ? AND NOT EXISTS ('
      'SELECT 1 FROM outbox WHERE outbox.machine_id = births.machine_id '
      'AND outbox.agent_id = births.agent_id '
      'AND outbox.chat_id IN (births.temporary_id, births.chat_id))',
      [now.subtract(_rememberBirths).microsecondsSinceEpoch],
    );
    return [
      for (final row in _db.select('SELECT * FROM births'))
        Birth(
          temporary: ChatRef(
            machineId: row['machine_id'] as String,
            agentId: row['agent_id'] as String,
            chatId: row['temporary_id'] as String,
          ),
          requestId: row['request_id'] as String,
          chatId: row['chat_id'] as String?,
          hasArrived: row['has_arrived'] == 1,
        ),
    ];
  }

  /// In the order in which they were written.
  List<(ChatRef, Parcel)> parcels() => [
    for (final row in _db.select('SELECT * FROM outbox ORDER BY seq'))
      (
        ChatRef(
          machineId: row['machine_id'] as String,
          agentId: row['agent_id'] as String,
          chatId: row['chat_id'] as String,
        ),
        Parcel(
          id: row['id'] as String,
          text: row['text'] as String,
          mode: SendMode.values.asNameMap()[row['mode']] ?? SendMode.now,
          createdAt: _time(row['created_at']),
          wantedAt: _time(row['wanted_at']),
          files: _filesOf(row['id'] as String),
          isShared: row['is_shared'] == 1,
          mayHaveLeft: row['may_have_left'] == 1,
          trouble: _decodeTrouble(row['trouble'] as String?),
          agreedTo: row['agreed_to'] as String?,
        ),
      ),
  ];

  List<ParcelFile> _filesOf(String id) => [
    for (final row in _db.select(
      'SELECT file, copy, receipt FROM outbox_files WHERE message_id = ? '
      'ORDER BY position',
      [id],
    ))
      ParcelFile(
        _files.decode(
          tryDecodeJsonObject(row.columnAt(0) as String) ?? const {},
          copy: row.columnAt(1) as String?,
        ),
        copy: row.columnAt(1) as String?,
        receipt: tryDecodeJsonObject(row.columnAt(2) as String?),
      ),
  ];

  /// Names of the copies that drafts refer to.
  Set<String> copiesInDrafts() => {
    for (final row in _db.select(
      "SELECT files FROM drafts WHERE files <> '[]'",
    ))
      for (final file in jsonDecode(row.columnAt(0) as String) as List<Object?>)
        ?asJsonMap(file)?.text('copy'),
  };

  /// Writes a new message, and [birth] if its chat is new as well.
  void add(ChatRef chat, Parcel parcel, {Birth? birth}) => _db.durable(() {
    if (birth != null) {
      _db.run('INSERT OR IGNORE INTO births VALUES(?, ?, ?, ?, NULL, 0, ?)', [
        ..._key(birth.temporary),
        birth.requestId,
        parcel.createdAt.microsecondsSinceEpoch,
      ]);
    }
    _db.run(
      'INSERT INTO outbox(id, machine_id, agent_id, chat_id, text, mode, '
      'created_at, wanted_at, is_shared, may_have_left) '
      'VALUES(?,?,?,?,?,?,?,?,?,0)',
      [
        parcel.id,
        ..._key(chat),
        parcel.text,
        parcel.mode.name,
        parcel.createdAt.microsecondsSinceEpoch,
        parcel.wantedAt.microsecondsSinceEpoch,
        parcel.isShared ? 1 : 0,
      ],
    );
    for (final (position, file) in parcel.files.indexed) {
      _db.run('INSERT INTO outbox_files VALUES(?, ?, ?, ?, NULL)', [
        parcel.id,
        position,
        jsonEncode(_files.encode(file.file)),
        file.copy,
      ]);
    }
  });

  /// The machine called the chat [chatId].
  void saveBirth(Birth birth, String chatId) => _db.durable(
    () => _db.run(
      'UPDATE births SET chat_id = ? WHERE machine_id = ? AND agent_id = ? '
      'AND temporary_id = ?',
      [chatId, ..._key(birth.temporary)],
    ),
  );

  /// To be called right before [parcel] is handed over.
  void saveLeaving(Parcel parcel) => _db.durable(
    () => _db.run('UPDATE outbox SET may_have_left = 1 WHERE id = ?', [
      parcel.id,
    ]),
  );

  void saveFile(Parcel parcel, int position) {
    // A copy can be ready after the end. It is made again then.
    if (_db.isClosed) return;
    _db.durable(
      () => _db.run(
        'UPDATE outbox_files SET copy = ?, receipt = ? '
        'WHERE message_id = ? AND position = ?',
        [
          parcel.files[position].copy,
          _encode(parcel.files[position].receipt),
          parcel.id,
          position,
        ],
      ),
    );
  }

  /// Everything about [parcel] that changes, but its copies.
  void saveState(Parcel parcel) => _db.durable(() {
    _db.run(
      'UPDATE outbox SET wanted_at = ?, may_have_left = ?, trouble = ?, '
      'agreed_to = ? WHERE id = ?',
      [
        parcel.wantedAt.microsecondsSinceEpoch,
        parcel.mayHaveLeft ? 1 : 0,
        _encode(_encodeTrouble(parcel.trouble)),
        parcel.agreedTo,
        parcel.id,
      ],
    );
    for (final (position, file) in parcel.files.indexed) {
      _db.run(
        'UPDATE outbox_files SET receipt = ? '
        'WHERE message_id = ? AND position = ?',
        [_encode(file.receipt), parcel.id, position],
      );
    }
  });

  /// [arrivedIn] is the birth whose first message this was.
  void remove(Iterable<Parcel> parcels, {Birth? arrivedIn}) => _db.durable(() {
    for (final parcel in parcels) {
      _db
        ..run('DELETE FROM outbox WHERE id = ?', [parcel.id])
        ..run('DELETE FROM outbox_files WHERE message_id = ?', [parcel.id]);
    }
    if (arrivedIn != null) {
      _db.run(
        'UPDATE births SET has_arrived = 1 WHERE machine_id = ? '
        'AND agent_id = ? AND temporary_id = ?',
        _key(arrivedIn.temporary),
      );
    }
  });

  void removeMachine(String machineId) => _db.erase(() {
    _db
      ..run(
        'DELETE FROM outbox_files WHERE message_id IN '
        '(SELECT id FROM outbox WHERE machine_id = ?)',
        [machineId],
      )
      ..run('DELETE FROM outbox WHERE machine_id = ?', [machineId])
      ..run('DELETE FROM births WHERE machine_id = ?', [machineId]);
  });

  static List<Object?> _key(ChatRef ref) => [
    ref.machineId,
    ref.agentId,
    ref.chatId,
  ];

  static DateTime _time(Object? microseconds) =>
      DateTime.fromMicrosecondsSinceEpoch(microseconds! as int, isUtc: true);

  static String? _encode(JsonMap? json) =>
      json == null ? null : jsonEncode(json);

  static JsonMap? _encodeTrouble(Trouble? trouble) => trouble == null
      ? null
      : withoutNulls({
          'kind': trouble.kind.name,
          'detail': trouble.detail,
          'suggestion': trouble.suggestion,
          'request_id': trouble.requestId,
          'question': trouble.question,
          'missing': trouble.missing,
          'reason': trouble.reason,
          if (trouble.reasonDetails.isNotEmpty)
            'reason_details': trouble.reasonDetails,
        });

  static Trouble? _decodeTrouble(String? text) {
    if (text == null) return null;
    final json = tryDecodeJsonObject(text) ?? const {};
    return Trouble(
      TroubleKind.values.asNameMap()[json.str('kind')] ?? TroubleKind.broken,
      detail: json.str('detail'),
      suggestion: json.str('suggestion'),
      requestId: json.str('request_id'),
      question: json.str('question'),
      missing: json.str('missing'),
      reason: json.str('reason'),
      reasonDetails: json.strings('reason_details'),
    );
  }
}
