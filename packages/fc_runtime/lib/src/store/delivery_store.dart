import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/channel.dart';
import '../api/prompt.dart';
import 'codec.dart';
import 'state_db.dart';

/// Messages to channels and what became of them.
final class DeliveryStore {
  DeliveryStore(this._db, this._codec);

  final StateDb _db;
  final StoreCodec _codec;

  Delivery enqueue(
    OutgoingMessage message, {
    required String id,
    required DateTime now,
    String? sessionId,
    String? admissionId,
  }) {
    _db.run(
      '''
INSERT INTO deliveries (id, session_id, admission_id, channel, message_json,
  status, next_attempt_at, created_at, updated_at)
VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?)''',
      [
        id,
        sessionId,
        admissionId,
        message.target.channel,
        jsonEncode(_codec.outgoingToJson(message)),
        now.epochSeconds,
        now.epochSeconds,
        now.epochSeconds,
      ],
    );
    return find(id)!;
  }

  Delivery? find(String id) {
    final row = _db.selectOne('SELECT * FROM deliveries WHERE id = ?', [id]);
    return row == null ? null : _codec.deliveryFromRow(row);
  }

  /// The message whose id begins with [start], when there is only one.
  Delivery? startingWith(String start) {
    final rows = _db.select(
      'SELECT * FROM deliveries WHERE substr(id, 1, ?) = ? LIMIT 2',
      [start.length, start],
    );
    return rows.length == 1 ? _codec.deliveryFromRow(rows.single) : null;
  }

  /// What arrived in a chat, newest first.
  List<Delivery> sentTo(DeliveryTarget chat, {int limit = 200}) =>
      _in(chat, "status = 'sent'", 'IS NULL', limit);

  /// What arrived in the chat that [chatIds] stand for [after] a moment, newest
  /// first.
  List<Delivery> arrivedIn(
    String channel,
    Set<String> chatIds, {
    required DateTime after,
    int limit = 30,
  }) => [
    for (final row in _db.select(
      "SELECT * FROM deliveries WHERE status = 'sent' AND updated_at > ? "
      "AND channel = ? AND json_extract(message_json, '\$.target.chat_id') "
      'IN (${List.filled(chatIds.length, '?').join(', ')}) '
      "AND json_extract(message_json, '\$.change') IS NULL "
      // What only one person has seen is no news of the chat.
      "AND json_extract(message_json, '\$.only_for') IS NULL "
      'ORDER BY updated_at DESC, rowid DESC LIMIT ?',
      [after.epochSeconds, channel, ...chatIds, limit],
    ))
      _codec.deliveryFromRow(row),
  ];

  /// The message that the messenger knows as [externalId] in the chat that
  /// [chatIds] stand for.
  Delivery? sentAs(String externalId, String channel, Set<String> chatIds) =>
      switch (_db.selectOne(
        "SELECT * FROM deliveries WHERE status = 'sent' AND channel = ? "
        'AND instr(external_ids, ?) > 0 '
        "AND json_extract(message_json, '\$.target.chat_id') "
        'IN (${List.filled(chatIds.length, '?').join(', ')}) '
        "AND json_extract(message_json, '\$.change') IS NULL LIMIT 1",
        [channel, jsonEncode(externalId), ...chatIds],
      )) {
        final row? => _codec.deliveryFromRow(row),
        null => null,
      };

  /// What was changed in a chat afterwards, newest first, or is going to be with
  /// [alsoWaiting].
  List<Delivery> changesIn(
    DeliveryTarget chat, {
    bool alsoWaiting = false,
    int limit = 1000,
  }) => _in(
    chat,
    alsoWaiting
        ? "status IN ('sent', 'sending', 'pending')"
        : "status = 'sent'",
    'IS NOT NULL',
    limit,
  );

  List<Delivery> _in(
    DeliveryTarget chat,
    String state,
    String change,
    int limit,
  ) => [
    for (final row in _db.select(
      'SELECT * FROM deliveries WHERE $state AND channel = ? '
      "AND json_extract(message_json, '\$.target.chat_id') = ? "
      "AND json_extract(message_json, '\$.change') $change "
      'ORDER BY created_at DESC, rowid DESC LIMIT ?',
      [chat.channel, chat.chatId, limit],
    ))
      _codec.deliveryFromRow(row),
  ];

  /// Everything that is not finished, oldest first.
  List<Delivery> get open => [
    for (final row in _db.select(
      "SELECT * FROM deliveries WHERE status IN ('pending', 'sending', "
      "'failed', 'unknown') ORDER BY created_at, rowid",
    ))
      _codec.deliveryFromRow(row),
  ];

  /// Pending messages whose time has come, oldest first.
  List<Delivery> due(DateTime now, {int limit = 20}) => [
    for (final row in _db.select(
      "SELECT * FROM deliveries WHERE status = 'pending' "
      'AND next_attempt_at <= ? ORDER BY created_at, rowid LIMIT ?',
      [now.epochSeconds, limit],
    ))
      _codec.deliveryFromRow(row),
  ];

  /// Everything that waits to be sent, also what is not due yet, oldest first.
  List<Delivery> get pending => [
    for (final row in _db.select(
      "SELECT * FROM deliveries WHERE status = 'pending' "
      'ORDER BY created_at, rowid',
    ))
      _codec.deliveryFromRow(row),
  ];

  DateTime? get nextAttemptAt => _db
      .selectOne(
        'SELECT MIN(next_attempt_at) AS at FROM deliveries '
        "WHERE status = 'pending'",
      )
      ?.timeOrNull('at');

  void markSending(String id, {required DateTime now}) => _db.run(
    "UPDATE deliveries SET status = 'sending', attempts = attempts + 1, "
    'updated_at = ? WHERE id = ?',
    [now.epochSeconds, id],
  );

  void finish(
    String id,
    DeliveryStatus status, {
    required DateTime now,
    List<String> externalIds = const [],
    String? error,
  }) => _db.run(
    'UPDATE deliveries SET status = ?, external_ids = ?, error = ?, '
    'next_attempt_at = NULL, updated_at = ? WHERE id = ?',
    [
      status.name,
      if (externalIds.isEmpty) null else jsonEncode(externalIds),
      error,
      now.epochSeconds,
      id,
    ],
  );

  /// Puts a message back until [until]. [countsAttempt] is false when the
  /// attempt says nothing about the message, such as a rate limit.
  void postpone(
    String id, {
    required DateTime until,
    required DateTime now,
    String? error,
    bool countsAttempt = true,
  }) => _db.run(
    "UPDATE deliveries SET status = 'pending', next_attempt_at = ?, "
    'error = ?, updated_at = ?, attempts = attempts - ? WHERE id = ?',
    [
      until.epochSeconds,
      error,
      now.epochSeconds,
      if (countsAttempt) 0 else 1,
      id,
    ],
  );

  /// Lets a message start over as if it was new, at the end of its queue.
  void restart(String id, {required DateTime now}) => _db.run(
    "UPDATE deliveries SET status = 'pending', attempts = 0, error = NULL, "
    'next_attempt_at = ?, created_at = ?, updated_at = ? WHERE id = ?',
    [now.epochSeconds, now.epochSeconds, now.epochSeconds, id],
  );

  /// Takes everything that waits for something that may have arrived.
  void markAllSending() => _db.run(
    "UPDATE deliveries SET status = 'sending' WHERE status = 'pending'",
  );

  /// Messages that were on their way when an earlier process ended. They may
  /// have arrived.
  int markInterrupted({required DateTime now}) => _db.run(
    "UPDATE deliveries SET status = 'unknown', next_attempt_at = NULL, "
    "error = 'The app was closed while sending', updated_at = ? "
    "WHERE status = 'sending'",
    [now.epochSeconds],
  );

  void delete(String id) =>
      _db.run('DELETE FROM deliveries WHERE id = ?', [id]);

  int prune({required DateTime before}) => _db.run(
    "DELETE FROM deliveries WHERE status = 'sent' AND updated_at < ?",
    [before.epochSeconds],
  );
}
