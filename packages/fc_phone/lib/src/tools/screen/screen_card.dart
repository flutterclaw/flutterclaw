import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:fc_runtime/fc_runtime.dart' show ToolActionSummary;

import '../../phone/ability.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import 'screen_opening.dart';
import 'screen_picture.dart';

/// The card for operating apps until the turn ends.
///
/// It names every app, and an answer that is kept is kept for each of them:
/// whoever may operate one can do everything in it.
Future<ToolActionSummary> openingCard(ToolRequest request) async {
  final args = request.arguments;
  final say = request.say;
  final names = ScreenOpening.namesIn(args);
  final reason = detail(
    say,
    args.require('task', max: 200),
    (text) => say('Reason: {text}', {'text': text}),
  );
  if (ScreenOpening.isCurrent(names)) {
    return card(
      say,
      say('Use an app on the screen'),
      operation: 'open_app',
      explanation: _explained(say),
      lines: [say('The app that is open now'), reason],
    );
  }
  final apps =
      await request.find(PhoneAbility.apps, request.phone.apps.list) ??
      const [];
  final found = [
    for (final name in names) (name, appsNamed(apps, name).singleOrNull),
  ];
  final isKnown = found.every((entry) => entry.$2 != null);
  return card(
    say,
    names.length == 1
        ? say('Use an app on the screen')
        : say('Use {count} apps on the screen', {'count': names.length}),
    operation: 'open_app',
    explanation: isKnown ? _explained(say) : unknownToPhone(say),
    lines: [
      for (final (name, app) in found) ...[
        quoted(app?.name ?? name),
        if (app != null) say('App {name}', {'name': oneLineOf(app.id, 200)}),
      ],
      reason,
    ],
    grants: {
      if (isKnown)
        for (final (_, app) in found)
          'open_app ${app!.id}': say('using {app} on the screen', {
            'app': quoted(app.name),
          }),
    },
  );
}

String _explained(Phrases say) => say(
  'It sees and uses this until its answer is complete, also after it has read '
  'there what others wrote. You can watch, pause and stop it.',
);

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
      'wait' => say('Wait for the screen'),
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
