import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:sqlite3/sqlite3.dart' show Row;

import '../api/chat_reminder.dart';
import '../api/cron.dart';
import '../api/prompt.dart';
import 'codec.dart';
import 'state_db.dart';

/// Reminders that come as messages. Only those that are still to come.
final class ChatReminderStore {
  ChatReminderStore(this._db);

  final StateDb _db;

  /// The next one first.
  List<ChatReminder> all({String? agentId}) => [
    for (final row in _db.select(
      'SELECT * FROM chat_reminders WHERE (? IS NULL OR agent_id = ?) '
      'ORDER BY next_at, created_at',
      [agentId, agentId],
    ))
      _read(row),
  ];

  ChatReminder? find(String id) {
    final row = _db.selectOne('SELECT * FROM chat_reminders WHERE id = ?', [
      id,
    ]);
    return row == null ? null : _read(row);
  }

  DateTime? nextAt() => _db
      .selectOne('SELECT MIN(next_at) AS at FROM chat_reminders')
      ?.timeOrNull('at');

  void save(ChatReminder it) => _db.run(
    '''
INSERT INTO chat_reminders (id, agent_id, session_id, channel, chat_id,
  thread_id, title, body, schedule, next_at, is_silent, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (id) DO UPDATE SET next_at = excluded.next_at''',
    [
      it.id,
      it.agentId,
      it.sessionId,
      it.target.channel,
      it.target.chatId,
      it.target.threadId,
      it.title,
      it.body,
      jsonEncode(it.schedule.toJson()),
      it.nextAt.epochSeconds,
      if (it.isSilent) 1 else 0,
      it.createdAt.epochSeconds,
    ],
  );

  /// Whether it was there.
  bool delete(String id) =>
      _db.run('DELETE FROM chat_reminders WHERE id = ?', [id]) > 0;

  static ChatReminder _read(Row row) {
    final next = row.time('next_at');
    return ChatReminder(
      id: row.str('id'),
      agentId: row.str('agent_id'),
      sessionId: row.strOrNull('session_id'),
      target: DeliveryTarget(
        channel: row.str('channel'),
        chatId: row.str('chat_id'),
        threadId: row.strOrNull('thread_id'),
      ),
      title: row.str('title'),
      body: row.str('body'),
      // One nobody can read comes once, at the time that is known.
      schedule:
          CronSchedule.tryParse(
            asJsonMap(jsonDecode(row.str('schedule'))) ?? const {},
          ) ??
          RunOnce(next),
      nextAt: next,
      createdAt: row.time('created_at'),
      isSilent: row.flag('is_silent'),
    );
  }
}
