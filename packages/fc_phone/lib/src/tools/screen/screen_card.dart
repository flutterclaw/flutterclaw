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
  final name = args.require('app', max: 100);
  final isCurrent = name.toLowerCase() == 'current';
  final apps = isCurrent
      ? null
      : await request.find(PhoneAbility.apps, request.phone.apps.list);
  final app = appsNamed(apps ?? const [], name).singleOrNull;
  return card(
    'Operate an app on the screen',
    operation: 'open_app',
    explanation: app == null && !isCurrent
        ? unknownToPhone
        : 'It sees and operates this app until its answer is done. You can '
              'watch and stop it.',
    lines: [
      if (isCurrent) 'The app that is open now' else quoted(app?.name ?? name),
      if (app != null) 'App ${oneLineOf(app.id, 200)}',
      detail('What for', args.require('task', max: 200)),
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
  if (action == 'apps') {
    return card(
      'See which apps you have',
      operation: action,
      explanation: 'It sees the names of the apps on this phone.',
      always: (scope: 'apps', label: 'seeing which apps you have'),
    );
  }
  final args = request.arguments;
  final number = args.integer('element', min: 1, max: 1 << 30);
  final element = number == null ? null : seen?[number];
  final text = args.text('text', max: 10000, mayBeEmpty: true);
  return card(
    switch (action) {
      'look' => 'Look at the screen',
      'tap' => 'Tap on the screen',
      'long_press' => 'Press long on the screen',
      'type' => 'Type on the screen',
      'swipe' => 'Swipe over the screen',
      'scroll' => 'Scroll on the screen',
      _ => 'Press a key',
    },
    operation: action,
    explanation: 'It does this in an app you allowed in this turn.',
    lines: [
      if (element != null && !element.isSecret && element.label.isNotEmpty)
        'On ${quoted(element.label)}',
      detail('Key', args.text('key', max: 20)),
    ],
    body: text == null ? null : ('Text', text),
    always: (scope: 'act', label: 'operating the apps you allowed'),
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
