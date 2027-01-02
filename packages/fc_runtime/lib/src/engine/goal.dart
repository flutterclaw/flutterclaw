import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../api/prompt.dart';

/// Why the agent does not go on by itself with a goal. The names are stored.
enum GoalPause {
  /// The user wanted it.
  user,

  /// The agent asked something.
  asked,

  /// The user did not allow an action, or nobody answered.
  refused,
  failed,

  /// The process ended in the middle of a turn.
  closed,

  /// The battery is low, or the phone is too hot.
  energy,

  /// Its steps do not change any more.
  stuck,

  /// It has had all of its turns.
  limit,
}

/// Why the goal of a turn is paused that was stopped for [reason]. Null when its
/// session is gone, or something the user has written comes next and the agent
/// goes on after that.
GoalPause? pauseAfter(StopReason reason) => switch (reason) {
  StopReason.newMessage || StopReason.sessionDeleted => null,
  StopReason.shutdown => GoalPause.closed,
  StopReason.thermal => GoalPause.energy,
  StopReason.user || StopReason.timeLimit => GoalPause.user,
};

/// Turns of a goal before the agent waits for the user. It spends money while
/// nobody looks.
const int maxGoalTurns = 20;

/// What the owner wants to have achieved in a conversation. The agent goes on
/// with it by itself while steps of it are open.
@immutable
final class Goal {
  const Goal({
    required this.text,
    required this.todos,
    this.messageId,
    this.turns = 1,
    this.idle = 0,
    this.pause,
  });

  static Goal? fromJson(Object? value) {
    final json = asJsonMap(value);
    final text = json?.str('text');
    if (json == null || text == null) return null;
    return Goal(
      text: text,
      todos: json.str('todos') ?? '',
      messageId: json.integer('message_id'),
      turns: json.integer('turns') ?? 1,
      idle: json.integer('idle') ?? 0,
      pause: switch (json.str('pause')) {
        null => null,
        // One that a newer version knows.
        final name => GoalPause.values.asNameMap()[name] ?? GoalPause.user,
      },
    );
  }

  final String text;

  /// Digest of the list of steps when it was last looked at.
  final String todos;

  /// The message with the goal. Null until its turn has ended.
  final int? messageId;

  /// Turns it has had since it was set or resumed, with the one that runs.
  final int turns;

  /// How many of its latest turns have left the steps as they were.
  final int idle;
  final GoalPause? pause;

  Goal pausedFor(GoalPause? pause) => Goal(
    text: text,
    todos: todos,
    messageId: messageId,
    turns: turns,
    idle: idle,
    pause: pause,
  );

  JsonMap toJson() => withoutNulls({
    'text': text,
    'todos': todos,
    'message_id': messageId,
    'turns': turns,
    'idle': idle,
    'pause': pause?.name,
  });
}
