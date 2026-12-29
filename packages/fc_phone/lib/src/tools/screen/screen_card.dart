import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:fc_runtime/fc_runtime.dart' show ToolActionSummary;

import '../../phone/ability.dart';
import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import 'agent_chats.dart';
import 'protected_apps.dart';
import 'screen_deal.dart';
import 'screen_opening.dart';
import 'screen_permission.dart';
import 'screen_picture.dart';
import 'screen_shade.dart';
import 'screen_step.dart';

/// The card for operating apps until the turn ends.
///
/// It names every app, and an answer that is kept is kept for each of them:
/// whoever may operate one can do everything in it.
Future<ToolActionSummary> openingCard(
  ToolRequest request,
  AgentChats agentChats,
  NamedApps named, {
  ScreenView? inFront,
  String? obstacle,
}) async {
  final args = request.arguments;
  final say = request.say;
  final names = ScreenOpening.namesIn(args);
  final reason = detail(
    say,
    args.require('task', max: 200),
    (text) => say('Reason: {text}', {'text': text}),
  );
  final isCurrent = ScreenOpening.isCurrent(names);
  if (isCurrent && inFront == null) {
    return card(
      say,
      say('Use an app on the screen'),
      obstacle: obstacle,
      operation: 'open_app',
      explanation: _explained(say),
      lines: [say('The app that is open now'), reason],
    );
  }
  final link = ScreenOpening.linkIn(args);
  final people = ScreenOpening.peopleIn(args);
  final apps = withPages(
    await request.find(PhoneAbility.apps, request.phone.apps.list) ?? const [],
  );
  final found = isCurrent
      ? [(inFront!.app, ScreenOpening.inFront(inFront, apps))]
      : [for (final name in names) (name, appNamed(apps, name))];
  final isKnown = found.every((entry) => entry.$2 != null);
  final known = [for (final (_, app) in found) ?app];
  for (final app in known) {
    refuseProtected(app.id, app.name, app);
  }
  named.show(request.context.callId, known);
  return card(
    say,
    names.length == 1
        ? say('Use an app on the screen')
        : say('Use {count} apps on the screen', {'count': names.length}),
    obstacle: obstacle,
    operation: 'open_app',
    explanation: isKnown ? _explained(say) : unknownToPhone(say),
    recipients: [for (final who in people) quoted(who)],
    lines: [
      for (final (name, app) in found) ...[
        quoted(app?.name ?? name),
        if (app != null)
          say('App {name}', {'name': oneLineOf(appOfPage(app.id), 200)}),
        if (app?.care case final care?) explainCare(say, app!.name, care),
      ],
      if (link != null)
        say('Address: {address}', {'address': oneLineOf('$link', 300)}),
      reason,
    ],
    isDecidedOnPhone: known.any((app) => app.care != null),
    grants: {
      if (isKnown)
        for (final (_, app) in found)
          ScreenPermission.use(app!.id).scope: say(
            'using {app} on the screen',
            {'app': quoted(app.name)},
          ),
      if (isKnown)
        for (final app in ScreenOpening.toWriteIn([
          for (final (_, app) in found) app!,
        ]))
          for (final who in people)
            if (!agentChats.isOne(app.id, who))
              ScreenPermission.send(app.id, person: who).scope: _writing(
                say,
                who,
                app.name,
              ),
    },
  );
}

String _explained(Phrases say) => say(
  'It sees and uses this until its answer is complete, also after it has read '
  'there what others wrote. You can watch, pause and stop it.',
);

String _writing(Phrases say, String who, String app) =>
    say('writing to {who} in {app}', {'who': quoted(who), 'app': quoted(app)});

/// The card for the one touch that sends something or costs money, with what the
/// page says about it. [isWithAgent] says that an agent of this phone answers
/// there, see [AgentChats].
ToolActionSummary dealCard(
  ToolRequest request,
  ScreenDeal deal, {
  bool isWithAgent = false,
}) {
  final say = request.say;
  final app = quoted(deal.app);
  final person = deal.person;
  final heading = say.list([
    for (final it in deal.heading) quoted(it, max: 80),
  ]);
  final button = say('Button: {name}', {'name': quoted(deal.button, max: 80)});
  final words = [
    for (final words in [...deal.sums, ...deal.words])
      say('On the page: {words}', {'words': quoted(words, max: 120)}),
  ];
  final onPage = [
    if (heading.isNotEmpty)
      say('At the top of the page: {words}', {'words': heading}),
    ...words,
  ];
  switch (deal.kind) {
    case ScreenDealKind.send:
      return card(
        say,
        say('Send something in {app}', {'app': app}),
        operation: 'send',
        explanation: isWithAgent
            ? say(
                'An agent of this phone answers here and takes this for your '
                'words, so you are asked about each message.',
              )
            : say(
                'It is sent to the person or company on this page, in your name. '
                'Until its answer is complete, the agent can write there again.',
              ),
        recipients: [if (person != null) quoted(person)],
        lines: [
          if (person == null)
            heading.isEmpty
                ? say('The page does not say to whom.')
                : say('At the top of the page: {words}', {'words': heading}),
          button,
          ...words,
        ],
        body: deal.text,
        // Only where the app itself marks the name as that of the chat.
        grants: {
          if (person != null && !isWithAgent)
            ScreenPermission.send(deal.appId, person: person).scope: _writing(
              say,
              person,
              deal.app,
            ),
        },
      );
    case ScreenDealKind.pay:
      return card(
        say,
        say('Press a button about money in {app}', {'app': app}),
        operation: 'pay',
        explanation: say(
          'This can cost money. The agent presses it once, and only if the page '
          'still says the same.',
        ),
        lines: [button, ...onPage],
      );
    case ScreenDealKind.confirm:
      return card(
        say,
        say('Press a button in {app}', {'app': app}),
        operation: 'confirm',
        explanation: say(
          'This can install or remove something, change what apps may do, or show '
          'a secret. The agent presses it once, and only if the page still says '
          'the same.',
        ),
        lines: [
          button,
          if (deal.isOn case final isOn?)
            isOn ? say('It is on now.') : say('It is off now.'),
          ...onPage,
        ],
      );
  }
}

/// The card for typing a password or code from a message of the user. It says
/// where it goes and never what it is.
ToolActionSummary secretCard(
  ToolRequest request,
  ScreenView view,
  ScreenElement field,
  int length,
) {
  final say = request.say;
  return card(
    say,
    say('Type a password or code from your message'),
    operation: 'type_secret',
    explanation: say(
      'The agent has it from what you wrote in this conversation. It goes into '
      'this field only, and is not in the notes of what the agent did.',
    ),
    lines: [
      say('App {name}', {'name': quoted(view.appOf(field).name)}),
      say('Field: {name}', {
        'name': quoted(field.name ?? field.description ?? field.resource ?? ''),
      }),
      say('Characters: {count}', {'count': length}),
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
  final isRow = action == 'do';
  return card(
    say,
    isRow ? say('Do several things on the screen') : _deed(say, action),
    operation: action,
    explanation: say(
      'It does this in an app you have allowed for this answer.',
    ),
    lines: isRow
        ? [
            for (final step in ScreenStep.listIn(args)) ...[
              _named(say, step.action, _nameIn(step.args, seen)),
              ..._details(say, step.args),
              detail(
                say,
                step.args.text('text', max: 10000, mayBeEmpty: true),
                (text) => say('Text: {text}', {'text': text}),
              ),
            ],
          ]
        : [
            if (_nameIn(args, seen) case final name?)
              say('On {name}', {'name': quoted(name)}),
            ..._details(say, args),
          ],
    body: isRow ? null : args.text('text', max: 10000, mayBeEmpty: true),
    always: (scope: 'act', label: say('using the apps you allowed')),
  );
}

/// What the agent is about to do to [element], for whoever watches.
String deedOn(Phrases say, String action, ScreenElement? element) =>
    _named(say, action, element?.name);

String _named(Phrases say, String action, String? name) => name == null
    ? _deed(say, action)
    : say('{deed}: {details}', {
        'deed': _deed(say, action),
        'details': quoted(name, max: 60),
      });

/// The name of what [args] are about, or null.
String? _nameIn(Arguments args, ScreenPicture? seen) {
  if (args.text('find', max: 200) case final words?) return words;
  final number = args.integer('element', min: 1, max: 1 << 30);
  return number == null ? null : seen?[number]?.name;
}

List<String?> _details(Phrases say, Arguments args) => [
  for (final app in {
    ?args.text('app', max: 100),
    ...?args.texts('apps', max: 8, maxLength: 100),
  })
    quoted(app),
  if (args.text('url', max: 2000) case final link?)
    say('Address: {address}', {'address': oneLineOf(link, 300)}),
  detail(
    say,
    args.text('key', max: 20),
    (text) => say('Key: {text}', {'text': text}),
  ),
];

String _deed(Phrases say, String action) => switch (action) {
  'open_app' => say('Open an app'),
  'confirm' => say('Press a button you were asked about'),
  'type_secret' => say('Type a password or code from your message'),
  'look' => say('Look at the screen'),
  'wait' => say('Wait for the screen'),
  'tap' => say('Tap on the screen'),
  'double_tap' => say('Tap twice on the screen'),
  'long_press' => say('Press and hold on the screen'),
  'type' => say('Type on the screen'),
  'swipe' => say('Swipe on the screen'),
  'drag' => say('Drag something on the screen'),
  'pinch' => say('Zoom on the screen'),
  'scroll' => say('Scroll on the screen'),
  _ => say('Press a key'),
};
