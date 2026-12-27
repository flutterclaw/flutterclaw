import 'dart:convert';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/files.dart';
import 'client_db.dart';
import 'kept_files.dart';
import 'page_codec.dart';

/// The columns that name a chat, for the values of [refKey].
const String isRef = 'machine_id = ? AND agent_id = ? AND chat_id = ?';

List<Object?> refKey(ChatRef ref) => [ref.machineId, ref.agentId, ref.chatId];

/// Writes what is remembered into its tables. The caller has a transaction.
final class MemoryTables {
  const MemoryTables(this._db, this._files);

  final ClientDb _db;
  final KeptFiles _files;

  /// Takes chats out of the list and keeps the rest of them.
  void deleteRows(Iterable<ChatRef> chats) {
    for (final chat in chats) {
      _db.run('DELETE FROM chats WHERE $isRef', refKey(chat));
    }
  }

  void deleteChats(Iterable<ChatRef> chats) {
    for (final chat in chats) {
      for (final table in const ['chats', 'pages', 'drafts']) {
        _db.run('DELETE FROM $table WHERE $isRef', refKey(chat));
      }
    }
  }

  /// [value] is JSON. Null deletes the fact.
  void writeFact((String, String) key, String? value) {
    final (machineId, name) = key;
    if (value == null) {
      _db.run('DELETE FROM facts WHERE machine_id = ? AND name = ?', [
        machineId,
        name,
      ]);
    } else {
      _db.run('INSERT OR REPLACE INTO facts VALUES(?, ?, ?)', [
        machineId,
        name,
        value,
      ]);
    }
  }

  void writeDraft(ChatRef chat, ChatMessage? draft) {
    if (draft == null) {
      _db.run('DELETE FROM drafts WHERE $isRef', refKey(chat));
      return;
    }
    _db.run('INSERT OR REPLACE INTO drafts VALUES(?, ?, ?, ?, ?)', [
      ...refKey(chat),
      draft.text,
      jsonEncode([
        for (final file in draft.files)
          if (file is LocalFile) _files.encode(file),
      ]),
    ]);
  }

  void writePage(ChatRef chat, PageEncoder page, DateTime lookedAt) => _db.run(
    'INSERT OR REPLACE INTO pages VALUES(?, ?, ?, ?, ?, ?)',
    [...refKey(chat), page.facts, lookedAt.microsecondsSinceEpoch, page.take()],
  );

  void writeLook(ChatRef chat, DateTime at) => _db.run(
    'UPDATE pages SET looked_at = ? WHERE $isRef',
    [at.microsecondsSinceEpoch, ...refKey(chat)],
  );

  /// Keeps the pages that were looked at last.
  void dropOldPages({required int keep}) => _db.run(
    'DELETE FROM pages WHERE rowid IN '
    '(SELECT rowid FROM pages ORDER BY looked_at DESC LIMIT -1 OFFSET ?)',
    [keep],
  );
}
