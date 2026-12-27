import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/refusal.dart';
import 'codec.dart';
import 'state_db.dart';

/// Small values, and the counter of process starts.
final class MetaStore {
  MetaStore(this._db);

  final StateDb _db;

  String? read(String key) => _db
      .selectOne('SELECT value FROM state_meta WHERE key = ?', [key])
      ?.str('value');

  void write(String key, String? value) => value == null
      ? _db.run('DELETE FROM state_meta WHERE key = ?', [key])
      : _db.run(
          'INSERT INTO state_meta (key, value) VALUES (?, ?) '
          'ON CONFLICT (key) DO UPDATE SET value = excluded.value',
          [key, value],
        );

  Map<String, String> readAll(String prefix) => {
    for (final row in _db.select(
      r"SELECT key, value FROM state_meta WHERE key LIKE ? ESCAPE '\' "
      'ORDER BY key',
      ['${prefix.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%'],
    ))
      row.str('key'): row.str('value'),
  };

  /// Starts a new epoch. `wasClean` tells whether the previous process ended by
  /// [endEpoch]; it is true for a new database.
  ({int epoch, bool wasClean}) beginEpoch({
    required String instanceId,
    required DateTime now,
  }) => _db.transaction(() {
    final previous = _db.selectOne('SELECT * FROM runtime_epoch');
    final epoch = (previous?.integer('epoch') ?? 0) + 1;
    _db.run(
      '''
INSERT INTO runtime_epoch (singleton, epoch, instance_id, started_at)
VALUES (1, ?, ?, ?)
ON CONFLICT (singleton) DO UPDATE SET epoch = excluded.epoch,
  instance_id = excluded.instance_id, started_at = excluded.started_at,
  clean_shutdown = 0''',
      [epoch, instanceId, now.epochSeconds],
    );
    return (epoch: epoch, wasClean: previous?.flag('clean_shutdown') ?? true);
  });

  void endEpoch() => _db.run('UPDATE runtime_epoch SET clean_shutdown = 1');
}

/// Results of session mutations, kept so that a retry gets the same answer.
final class ReceiptStore {
  ReceiptStore(this._db);

  final StateDb _db;

  /// The stored receipt, or null for a new request. Refuses a request id that
  /// was used for something else.
  JsonMap? find({
    required String principalId,
    required String sessionId,
    required String requestId,
    required String digest,
  }) {
    final row = _db.selectOne(
      'SELECT digest, receipt_json FROM mutation_receipts '
      'WHERE principal_id = ? AND session_id = ? AND request_id = ?',
      [principalId, sessionId, requestId],
    );
    if (row == null) return null;
    if (row.str('digest') != digest) {
      throw const RuntimeRefusal(
        RefusalReason.admissionConflict,
        field: 'request_id',
        detail: 'This request id was used for a different change.',
      );
    }
    return tryDecodeJsonObject(row.str('receipt_json'));
  }

  void save({
    required String principalId,
    required String sessionId,
    required String requestId,
    required String digest,
    required JsonMap receipt,
    required DateTime now,
  }) => _db.run(
    'INSERT INTO mutation_receipts '
    '(principal_id, session_id, request_id, digest, receipt_json, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      principalId,
      sessionId,
      requestId,
      digest,
      jsonEncode(receipt),
      now.epochSeconds,
    ],
  );

  int prune({required DateTime before}) => _db.run(
    'DELETE FROM mutation_receipts WHERE created_at < ?',
    [before.epochSeconds],
  );
}
