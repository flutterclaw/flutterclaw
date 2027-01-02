import 'package:fc_core/fc_core.dart';

import 'goal.dart';

/// Tells people why the agent does not go on, and what they can do.
String describePause(GoalPause pause, Phrases say) => switch (pause) {
  GoalPause.user => say('The goal is paused. Go on with /goal resume.'),
  GoalPause.asked => say(
    'The goal waits for your answer. Then the agent goes on by itself.',
  ),
  GoalPause.refused => say(
    'The goal is paused, because something was not allowed. Say what to do '
    'instead, or go on with /goal resume.',
  ),
  GoalPause.failed => say(
    'The goal is paused, because the agent could not go on. Try again with '
    '/goal resume.',
  ),
  GoalPause.closed => say(
    'The goal is paused, because the app was closed. Go on with '
    '/goal resume.',
  ),
  GoalPause.energy => say(
    'The goal is paused to spare the phone: the battery is low, or the '
    'phone is too hot. Go on later with /goal resume.',
  ),
  GoalPause.stuck => say(
    'The goal is paused, because the agent makes no progress. Say what to '
    'change, and go on with /goal resume.',
  ),
  GoalPause.limit => say(
    'The goal is paused after {count} turns. Go on with /goal resume.',
    {'count': maxGoalTurns},
  ),
};

String describeEnd(Phrases say) =>
    say('No step of the goal is open any more, so the agent stops here.');
