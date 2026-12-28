import 'package:fc_core/fc_core.dart' show Phrases;

import '../lending/lending_failure.dart';
import '../phone/phone_error.dart';

/// Why a request came to nothing, for the history. The messages of the errors
/// are for the agent, and tell it what to do next.
String problemInWords(Phrases say, Object error) => switch (error) {
  PhoneUnavailable(:final obstacle) => switch (obstacle) {
    Obstacle.unsupported => say('This phone cannot do that.'),
    Obstacle.notAllowed => say(
      'The settings of the phone do not allow this app to do that.',
    ),
    Obstacle.needsScreen => say('The app was not open.'),
    Obstacle.switchedOff => say(
      'Something it needs is turned off in the settings of the phone.',
    ),
    Obstacle.busy => say('The phone could not do it at that moment.'),
    Obstacle.dismissed => say('You closed it.'),
  },
  LendingFailure() => say(
    'The agent asked for something that is not possible.',
  ),
  _ => say('It did not work.'),
};
