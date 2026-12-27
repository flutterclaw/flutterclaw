import 'package:fc_core/fc_core.dart';

/// Joins neighbouring messages of the same role, for formats that want user
/// and assistant to take turns.
///
/// Two people typing in a group, or tool results followed by a note from the
/// user, are ordinary; inventing an answer between them would put words in the
/// model's mouth.
List<JsonMap> mergeTurns(List<JsonMap> messages, String contentKey) {
  final merged = <JsonMap>[];
  for (final message in messages) {
    final blocks = message.list(contentKey);
    if (blocks.isEmpty) continue;
    final last = merged.lastOrNull;
    if (last != null && last['role'] == message['role']) {
      last[contentKey] = [...last.list(contentKey), ...blocks];
    } else {
      merged.add({...message});
    }
  }
  return merged;
}

/// Makes [messages] begin and end with the user, which Claude requires.
///
/// A conversation can begin with a message the assistant sent on its own, such
/// as the result of a scheduled task.
List<JsonMap> startAndEndWithUser(
  List<JsonMap> messages,
  JsonMap Function(String text) text,
) {
  JsonMap user(String note) => {
    'role': 'user',
    'content': [text(note)],
  };
  return [
    if (messages.firstOrNull?['role'] != 'user')
      user('(The conversation starts here.)'),
    ...messages,
    if (messages.lastOrNull?['role'] == 'assistant') user('(Go on.)'),
  ];
}
