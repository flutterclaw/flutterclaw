import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:sqlite3/sqlite3.dart' show ResultSet;

import '../api/prompt.dart';
import 'codec.dart';
import 'state_db.dart';

/// What is known about the files in `media/`.
final class AttachmentStore {
  AttachmentStore(this._db, this._codec);

  final StateDb _db;
  final StoreCodec _codec;

  /// Hashes of all content that a message, a waiting prompt or an unsent
  /// delivery needs. Attachments of prompts that were never sent do not count.
  Set<String> get referencedHashes => hashesNeededIn(_db.select);

  /// The same for any database of the runtime, such as a copy.
  static Set<String> hashesNeededIn(ResultSet Function(String sql) select) {
    final hash = RegExp(r'"sha256":"([0-9a-f]{64})"');
    return {
      for (final row in select('''
SELECT media AS json FROM messages WHERE media IS NOT NULL
UNION ALL SELECT payload_json FROM session_admissions
  WHERE status IN ('queued', 'started', 'unknown')
UNION ALL SELECT message_json FROM deliveries
  WHERE status IN ('pending', 'sending', 'failed', 'unknown')
'''))
        for (final match in hash.allMatches(row.str('json'))) match[1]!,
    };
  }

  /// Forgets the attachments with this content. Returns how many there were.
  int forget(String sha256) =>
      _db.run('DELETE FROM attachments WHERE sha256 = ?', [sha256]);

  /// When content with this hash was last imported.
  DateTime? lastImportOf(String sha256) => _db
      .selectOne(
        'SELECT MAX(created_at) AS at FROM attachments WHERE sha256 = ?',
        [sha256],
      )
      ?.timeOrNull('at');

  void add(Attachment attachment, {required DateTime now}) => _db.run(
    'INSERT OR IGNORE INTO attachments '
    '(id, name, mime_type, path, sha256, bytes, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?)',
    [
      attachment.id,
      attachment.name,
      attachment.mimeType,
      _codec.encodePath(attachment.blob.path),
      attachment.blob.sha256,
      attachment.blob.bytes,
      now.epochSeconds,
    ],
  );

  Attachment? find(String id) {
    final row = _db.selectOne('SELECT * FROM attachments WHERE id = ?', [id]);
    return row == null
        ? null
        : Attachment(
            id: row.str('id'),
            name: row.str('name'),
            mimeType: row.str('mime_type'),
            blob: BlobRef(
              path: _codec.decodePath(row.str('path'))!,
              sha256: row.str('sha256'),
              bytes: row.integer('bytes'),
            ),
          );
  }
}
