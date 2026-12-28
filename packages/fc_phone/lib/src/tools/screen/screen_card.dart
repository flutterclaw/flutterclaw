import 'package:fc_runtime/fc_runtime.dart' show ToolActionSummary;

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import 'screen_picture.dart';

/// The card for operating an app until the turn ends.
///
/// Every app is asked about in every turn, because whoever may operate one can do
/// everything in it.
Future<ToolActionSummary> openingCard(ToolRequest request) async {
  final args = request.arguments;
  final say = request.say;
  final name = args.require('app', max: 100);
  final isCurrent = name.toLowerCase() == 'current';
  final apps = isCurrent
      ? null
      : await request.find(PhoneAbility.apps, request.phone.apps.list);
  final app = appsNamed(apps ?? const [], name).singleOrNull;
  return card(
    say,
    say('Use an app on the screen'),
    operation: 'open_app',
    explanation: app == null && !isCurrent
        ? unknownToPhone(say)
        : say(
            'It sees and uses this app until its answer is complete. You can watch '
            'and stop it.',
          ),
    lines: [
      if (isCurrent)
        say('The app that is open now')
      else
        quoted(app?.name ?? name),
      if (app != null) say('App {name}', {'name': oneLineOf(app.id, 200)}),
      detail(
        say,
        args.require('task', max: 200),
        (text) => say('Reason: {text}', {'text': text}),
      ),
    ],
  );
}

/// The card for everything else. [seen] is the screen the model knows, for the
/// names behind its numbers.
ToolActionSummary screenCard(
  ToolRequest request,
  String action,
  ScreenPicture? seen,
) {
  final say = request.say;
  if (action == 'apps') {
    return card(
      say,
      say('See which apps you have'),
      operation: action,
      explanation: say('It sees the names of the apps on this phone.'),
      always: (scope: 'apps', label: say('seeing which apps you have')),
    );
  }
  final args = request.arguments;
  final number = args.integer('element', min: 1, max: 1 << 30);
  final element = number == null ? null : seen?[number];
  final text = args.text('text', max: 10000, mayBeEmpty: true);
  return card(
    say,
    switch (action) {
      'look' => say('Look at the screen'),
      'tap' => say('Tap on the screen'),
      'long_press' => say('Press and hold on the screen'),
      'type' => say('Type on the screen'),
      'swipe' => say('Swipe on the screen'),
      'scroll' => say('Scroll on the screen'),
      _ => say('Press a key'),
    },
    operation: action,
    explanation: say(
      'It does this in an app you have allowed for this answer.',
    ),
    lines: [
      if (element != null && !element.isSecret && element.label.isNotEmpty)
        say('On {name}', {'name': quoted(element.label)}),
      detail(
        say,
        args.text('key', max: 20),
        (text) => say('Key: {text}', {'text': text}),
      ),
    ],
    body: text,
    always: (scope: 'act', label: say('using the apps you allowed')),
  );
}

/// The apps that are called [name] or have it as their id.
List<PhoneApp> appsNamed(List<PhoneApp> apps, String name) {
  final wanted = name.toLowerCase();
  return [
    for (final app in apps)
      if (app.id.toLowerCase() == wanted || app.name.toLowerCase() == wanted)
        app,
  ];
}
