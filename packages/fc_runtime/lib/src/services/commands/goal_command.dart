import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../engine/goal.dart';
import '../../engine/goal_words.dart';
import '../../engine/goals.dart';
import '../shared/text.dart';
import 'slash_command.dart';

/// `/goal`, with the words of Hermes for the state of a goal.
SlashCommand goalCommand(Phrases say) => SlashCommand(
  CommandInfo(
    name: 'goal',
    description: say('Work on something until it is achieved'),
    arguments: say('<goal> | status | pause | resume | clear'),
  ),
  _goal,
);

/// What is no goal when nothing follows it.
const Set<String> _words = {
  '',
  'status',
  'pause',
  'resume',
  'clear',
  'stop',
  'done',
};

Future<CommandOutcome> _goal(CommandCall call) async {
  final word = call.arguments.toLowerCase();
  if (_words.contains(word)) {
    return call.refusalUnlessOwner ?? await _manage(call, word);
  }
  // For others it is one task: only the owner decides that the agent works on
  // while nobody looks.
  final isOwner = call.refusalUnlessOwner == null;
  if (isOwner) {
    final goals = Goals(call.kernel);
    await goals.dropNext(call.session.id);
    goals.set(call.session.id, call.arguments);
  }
  return CommandPrompt(
    Goals.taskOf(call.arguments),
    display: '/goal ${call.arguments}',
    notice: isOwner
        ? call.say(
            'The agent goes on by itself while steps are open, for up to '
            '{count} turns. Stop it with /goal pause.',
            {'count': maxGoalTurns},
          )
        : null,
  );
}

Future<CommandOutcome> _manage(CommandCall call, String word) async {
  final goals = Goals(call.kernel);
  final id = call.session.id;
  final goal = goals.of(id);
  if (goal == null) {
    return CommandReply(
      call.say('This chat has no goal. Set one with /goal <goal>.'),
    );
  }
  switch (word) {
    case 'pause':
      await goals.pause(id);
      return CommandReply(describePause(GoalPause.user, call.say));
    case 'resume':
      goals.resume(id, goal);
      return CommandPrompt(
        goals.nextTaskOf(id, goal, opening: 'Go on with the goal I gave you.'),
        display: '/goal resume',
      );
    case 'clear' || 'stop' || 'done':
      goals.clear(id);
      await goals.dropNext(id);
      return CommandReply(
        call.say('The goal is gone. The agent does not go on by itself.'),
      );
  }
  return CommandReply(
    [
      call.say('Goal: {goal}', {'goal': shorten(oneLine(goal.text), 300)}),
      if (goal.pause case final pause?)
        describePause(pause, call.say)
      else
        call.say('Turn {number} of {count}. Open steps: {open}.', {
          'number': goal.turns,
          'count': maxGoalTurns,
          'open': goals.openSteps(id).length,
        }),
    ].join('\n'),
  );
}
