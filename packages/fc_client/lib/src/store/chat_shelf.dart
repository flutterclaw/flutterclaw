import '../api/chat.dart';
import 'client_db.dart';
import 'search_words.dart';

/// The remembered rows of the lists of chats.
final class ChatShelf {
  const ChatShelf(this._db);

  /// Per machine. The oldest are forgotten.
  static const int limit = 2000;

  final ClientDb _db;

  static const Set<ChatOrigin> _personal = {
    ChatOrigin.app,
    ChatOrigin.terminal,
    ChatOrigin.channel,
  };

  List<ChatSummary> read(String machineId, ChatFilter filter, int limit) {
    final origins = filter.origins ?? _personal;
    final words = searchWords(filter.query);
    final rows = _db.select(
      '''
      SELECT agent_id, chat_id, title, preview, origin, channel, active_at,
        is_pinned, is_archived, is_unread, failed_at
      FROM chats
      WHERE machine_id = ? AND is_archived = ?
        AND origin IN (${List.filled(origins.length, '?').join(', ')})
        ${filter.agentId == null ? '' : 'AND agent_id = ?'}
        ${'AND instr(words, ?) > 0 ' * words.length}
      ORDER BY is_pinned DESC, active_at DESC LIMIT ?
      ''',
      [
        machineId,
        filter.archived ? 1 : 0,
        for (final origin in origins) origin.name,
        ?filter.agentId,
        ...words,
        limit,
      ],
    );
    return [
      for (final row in rows)
        ChatSummary(
          ref: ChatRef(
            machineId: machineId,
            agentId: row.columnAt(0) as String,
            chatId: row.columnAt(1) as String,
          ),
          title: row.columnAt(2) as String?,
          preview: row.columnAt(3) as String?,
          origin: ChatOrigin.values.asNameMap()[row.columnAt(4)]!,
          channel: row.columnAt(5) as String?,
          lastActiveAt: _time(row.columnAt(6) as int?),
          isPinned: row.columnAt(7) == 1,
          isArchived: row.columnAt(8) == 1,
          isUnread: row.columnAt(9) == 1,
          failedAt: _time(row.columnAt(10) as int?),
        ),
    ];
  }

  static DateTime? _time(int? microseconds) => microseconds == null
      ? null
      : DateTime.fromMicrosecondsSinceEpoch(microseconds, isUtc: true);

  /// To be called in a transaction.
  void write(Iterable<ChatSummary> chats) {
    final machines = <String>{};
    for (final chat in chats) {
      machines.add(chat.ref.machineId);
      _db.run(
        'INSERT OR REPLACE INTO chats VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [
          chat.ref.machineId,
          chat.ref.agentId,
          chat.ref.chatId,
          chat.title,
          chat.preview,
          chat.origin.name,
          chat.channel,
          chat.lastActiveAt?.microsecondsSinceEpoch,
          chat.isPinned ? 1 : 0,
          chat.isArchived ? 1 : 0,
          chat.isUnread ? 1 : 0,
          foldForSearch('${chat.title ?? ''} ${chat.preview ?? ''}'),
          chat.failedAt?.microsecondsSinceEpoch,
        ],
      );
    }
    for (final machineId in machines) {
      _db.run(
        '''
        DELETE FROM chats WHERE rowid IN (
          SELECT rowid FROM chats WHERE machine_id = ?
          ORDER BY is_pinned DESC, active_at DESC LIMIT -1 OFFSET ?)
        ''',
        [machineId, limit],
      );
    }
  }
}
