import 'package:fc_core/fc_core.dart';

import '../support/schema.dart';
import 'screen_step.dart';

const String screenDescription =
    'Operates other apps on the screen of this phone, for what no other tool '
    'can do. Begin with open_app, say in task what you are going to do and name '
    'in apps all apps you need, so that the user is asked once. Then go on '
    'without asking until the task is done. Every action returns what the '
    'screen shows, with numbers like [5] for element, so look only to read '
    'on or for a picture. Put what you can plan into one "do" with several '
    'steps, using find for things you do not see yet. The button that sends to '
    'somebody new needs the action send, one that costs money pay: the user is '
    'asked then. One that installs, removes, gives a right or shows a secret '
    'needs confirm. "Notifications" and "Settings" can be opened like apps. The '
    'user types passwords; type_secret types one from their message.';

/// The fields of a step, without a word for those in a list of steps: the same
/// ones stand beside them with an explanation.
JsonMap _fields({required bool isExplained}) {
  String? tell(String text) => isExplained ? text : null;
  return {
    'app': string(
      tell('open_app: its name, or "current" for the one in front'),
    ),
    'url': string(tell('open_app: a page or link to open in it')),
    'element': integer(),
    'find': string(
      tell('Instead of element: its words. look: only lines with them'),
    ),
    'x': integer(tell('Instead of element: a point, 0 to 1000 of the width')),
    'y': integer(tell('0 to 1000 of the height')),
    'to_element': integer(tell('swipe, drag')),
    'to_x': integer(),
    'to_y': integer(),
    'text': string(tell('type: replaces what is in the field')),
    'append': boolean(tell('type: after what is there')),
    'enter': boolean(tell('type: press Enter then')),
    'direction': choice([
      'down', 'up', 'left', 'right', //
    ], tell('scroll')),
    'times': integer(tell('scroll: 1 to 15')),
    'until': string(tell('scroll, wait: until these words are there')),
    'gone': string(tell('wait: until these words are gone')),
    'seconds': integer(tell('wait: 10 if not given')),
    'key': choice(ScreenStep.keys.keys.toList(), tell('press')),
    'zoom': choice(['in', 'out'], tell('pinch')),
    'duration': integer(tell('swipe, drag: milliseconds')),
  };
}

JsonMap screenParameters(Iterable<String> actions) => schema(
  {
    'action': action(actions.toList()),
    'apps': array(
      string(),
      'open_app: all apps the task needs, the one to open first',
    ),
    'people': array(
      string(),
      'open_app: to whom you are going to write there, as the app calls them, '
      'so that the user is not asked again for that',
    ),
    'task': string('open_app: what for, in a few words for the user'),
    'steps': array(
      schema(
        {'action': action(ScreenStep.actions), ..._fields(isExplained: false)},
        required: ['action'],
      ),
      'do: up to ${ScreenStep.most}, done until one does not work',
    ),
    ..._fields(isExplained: true),
    'picture': boolean(
      'Comes by itself where words say too little; true or false decides it',
    ),
    'after': string('type_secret: the user’s words right before it'),
    'before': string('type_secret: those right behind it, if it has blanks'),
    'offset': integer('look: from line'),
    'all': boolean('apps: hidden too'),
  },
  required: ['action'],
);
