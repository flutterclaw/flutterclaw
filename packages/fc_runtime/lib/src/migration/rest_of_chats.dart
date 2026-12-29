import 'package:sqlite3/sqlite3.dart' show Row;

import '../store/codec.dart';
import 'lived_home.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// Conversations on WhatsApp go on under the number of the person, by which this
/// version knows them. 2.0.0 left them the id they had in version 1.
final class RestOfChats {
  RestOfChats(this._trial, this._home, this._plan);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  void run() {
    final chats = [
      for (final row in _home.db.select(
        'SELECT id, session_key, chat_id, last_activity_at, ended_at '
        "FROM sessions WHERE source = 'whatsapp' AND chat_type = 'direct' "
        'ORDER BY last_activity_at, id',
      ))
        _withNumber(row),
    ];
    // By its key, the conversation that the next message goes to.
    final latest = {
      for (final chat in chats)
        if (chat.key case final key? when chat.isLive) key: chat.id,
    };
    // Of two under one number the earlier one ends first, because only one can
    // have the key.
    for (final chat in chats) {
      final next = latest[chat.key];
      final columns = {
        ...chat.changes,
        if (chat.isLive && next != null && next != chat.id) ...{
          'ended_at': chat.lastActivityAt,
          'end_reason': 'reset',
          'next_session_id': next,
        },
      };
      if (columns.isNotEmpty) _plan.chats.add((id: chat.id, columns: columns));
    }
  }

  ({
    String id,
    String? key,
    bool isLive,
    double? lastActivityAt,
    Map<String, Object?> changes,
  })
  _withNumber(Row row) {
    final chat = row.str('chat_id');
    final number = _trial.numbers[chat];
    final was = row.strOrNull('session_key');
    final key = number == null ? was : was?.replaceFirst(chat, number);
    return (
      id: row.str('id'),
      key: key,
      isLive: row['ended_at'] == null,
      lastActivityAt: row.realOrNull('last_activity_at'),
      changes: {
        if (number != null) ...{'chat_id': number, 'session_key': key},
      },
    );
  }
}
