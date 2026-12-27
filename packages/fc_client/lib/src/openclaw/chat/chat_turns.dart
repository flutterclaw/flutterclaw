import 'package:fc_openclaw/fc_openclaw.dart';

/// A message of the user and what the agent did about it, as far as it is in the
/// transcript.
final class ChatTurn {
  ChatTurn({this.user});

  final ChatMessage? user;

  /// The entries that are not from the user, in order.
  final List<ChatMessage> rows = [];

  /// The run that worked on it.
  String run = '';

  /// The message was said while [run] already worked.
  bool wasSteering = false;

  /// What the ids of the items of this turn are made of.
  String get name => wasSteering ? '$run@${submissionKey(user!)}' : run;
}

/// What names a message of the user in every state: the key it was sent with,
/// or else its place in the transcript.
String submissionKey(ChatMessage message) {
  final key = message.idempotencyKey;
  if (key == null) return 'm:${message.id ?? message.seq}';
  return key.endsWith(':user') ? key.substring(0, key.length - 5) : key;
}

/// Splits [rows] into turns. [isActive] says whether a run goes on, which
/// decides about messages that nothing followed yet.
List<ChatTurn> splitTurns(
  List<ChatMessage> rows,
  bool Function(String runId) isActive,
) {
  final turns = <ChatTurn>[];
  final runIds = <ChatTurn, String>{};
  ChatTurn? current;
  for (final row in rows) {
    if (row.role == ChatRole.user) {
      current = ChatTurn(user: row);
      turns.add(current);
      continue;
    }
    final runId = row.runId;
    final other = current == null ? null : runIds[current];
    if (current == null || (runId != null && other != null && runId != other)) {
      current = ChatTurn();
      turns.add(current);
    }
    current.rows.add(row);
    if (runId != null) runIds[current] = runId;
  }
  ChatTurn? previous;
  for (final turn in turns) {
    final key = turn.user == null ? null : submissionKey(turn.user!);
    final steered =
        previous != null &&
            key != null &&
            key != previous.run &&
            !isActive(key) &&
            isActive(previous.run)
        ? previous.run
        : null;
    turn
      ..run =
          runIds[turn] ??
          steered ??
          key ??
          'm:${turn.rows.firstOrNull?.id ?? turns.indexOf(turn)}'
      ..wasSteering =
          key != null && previous != null && turn.run == previous.run;
    previous = turn;
  }
  return turns;
}
