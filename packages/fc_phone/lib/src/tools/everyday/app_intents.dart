import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/app_pages.dart';
import '../../phone/everyday.dart';
import '../phone_tool.dart';
import '../screen/protected_apps.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'web_address.dart';

/// The arguments that only the actions `intent` and `pages` of `open` have.
final JsonMap intentArguments = {
  'app': string('For intent: name or package, if it has to be that one'),
  'intent': string(
    'For intent: what to do, such as android.intent.action.SEND; default VIEW',
  ),
  'type': string('For intent: MIME type'),
  'page': string('For intent: one page of the app, named by pages'),
  'extras': {
    'type': 'object',
    'description':
        'For intent: more data by its Android name, such as '
        '{"android.intent.extra.TEXT": "Hi"}',
  },
};

/// The app called [name], as its id. A package that is not in the list can be
/// one without an icon.
typedef FindApp = PhoneApp? Function(List<PhoneApp> apps, String name);

/// Starts what the arguments say, or says on a card what that would be.
final class AppIntents {
  const AppIntents(this._request, this._pages, this._findApp, this._named);

  final ToolRequest _request;
  final AppPages _pages;
  final FindApp _findApp;

  /// For the apps that the user has to have read on the card.
  final NamedApps _named;

  static const int _most = 2000;
  static const int _mostExtras = 20;

  Future<ToolActionSummary> describe() async {
    final say = _request.say;
    final found = await _request.find(PhoneAbility.apps, _wanted);
    final intent = found?.intent ?? _intentFor(_request.arguments.text('app'));
    // Null when the phone does not say which app that would be.
    final target = found?.target;
    final isChoice = target?.isChoice ?? false;
    final app = target == null || isChoice ? null : await _appOf(target);
    _named.show(_request.context.callId, [?app]);
    return card(
      say,
      isChoice
          ? say('Start an app that you choose')
          : say('Start another app with data'),
      operation: 'intent',
      explanation: say(
        'It opens on your screen and gets everything that stands here. What '
        'it does with that is up to the app.',
      ),
      lines: [
        if (target != null && !isChoice) quoted(target.name),
        if (app?.care case final care?) explainCare(say, app!.name, care),
        if (isChoice ? null : target?.id ?? intent.appId case final id?)
          say('App {name}', {'name': oneLineOf(id, 200)}),
        if (intent.page case final page?)
          say('Page {name}', {'name': quoted(page)}),
        say('What to do: {text}', {'text': _deed(say, intent)}),
        detail(
          say,
          intent.address?.toString(),
          (text) => say('Address: {address}', {'address': text}),
        ),
        detail(
          say,
          intent.type,
          (text) => say('Kind of data: {text}', {'text': text}),
        ),
        for (final MapEntry(:key, :value) in intent.extras.entries)
          say('{name} is {value}', {
            'name': quoted(key),
            'value': movedIn(
              value is List ? value.join('\n') : '$value',
              maxLength: _most * 2,
              say: say,
            ),
          }),
      ],
      canBeUndone: false,
      isDecidedOnPhone: app?.care != null,
      // Another word in the data is another question.
      always: target == null || isChoice
          ? null
          : (
              scope: 'intent ${_mark(intent, target)}',
              label: say('starting {name} with exactly this data', {
                'name': quoted(target.name),
              }),
            ),
    );
  }

  static String _mark(AppIntent intent, AppTarget target) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            target.id,
            intent.action,
            '${intent.address ?? ''}',
            intent.type,
            intent.page,
            intent.extras,
          ]),
        ),
      )
      .toString();

  Future<ToolResult> start() async {
    await _request.need(PhoneAbility.apps);
    final (:intent, :target) = await _wanted();
    if (!target.isChoice) {
      _named.check(_request.context.callId, [await _appOf(target)]);
    }
    await _request.wait(_pages.start(intent, target: target));
    return answer({
      'started': target.isChoice ? null : target.name,
      'app': target.isChoice ? null : target.id,
      'note': target.isChoice ? 'The user chooses the app.' : null,
    });
  }

  /// What [name] offers.
  Future<ToolResult> list(String name) async {
    await _request.need(PhoneAbility.apps);
    final id = await _appIn(name);
    final pages = await _request.wait(_pages.of(id));
    if (pages == null) throw PhoneToolError('There is no app $id.');
    // Those that say what they take come first.
    final sorted = [
      ...pages.where((page) => page.actions.isNotEmpty),
      ...pages.where((page) => page.actions.isEmpty),
    ];
    return answer({
      'app': id,
      'pages': [
        for (final page in sorted.take(40))
          withoutNulls({
            'page': page.name,
            'label': present(oneLineOf(page.label, 80)),
            'intents': _some(page.actions),
            'addresses': _some(page.addresses),
            'types': _some(page.types),
          }),
      ],
      'more': pages.length > 40 ? pages.length - 40 : null,
    });
  }

  static List<String>? _some(List<String> values) => values.isEmpty
      ? null
      : [for (final value in values.take(20)) oneLineOf(value, 200)];

  Future<({AppIntent intent, AppTarget target})> _wanted() async {
    final app = _request.arguments.text('app', max: 200);
    // What is wrong with the rest is said before the phone is asked.
    _intentFor(app);
    final intent = _intentFor(app == null ? null : await _appIn(app));
    final target = await _request.wait(_pages.targetOf(intent));
    if (target == null) {
      throw const PhoneToolError(
        'No app on this phone does that. The action pages says what an app '
        'can be started with.',
      );
    }
    refuseProtected(target.id, target.name);
    return (intent: intent, target: target);
  }

  /// What the phone knows about [target], also when it has no icon.
  Future<PhoneApp> _appOf(AppTarget target) async {
    final apps = await _request.wait(_request.phone.apps.list(isAll: true));
    return apps.where((app) => app.id == target.id).firstOrNull ??
        PhoneApp(id: target.id, name: target.name);
  }

  AppIntent _intentFor(String? app) {
    final args = _request.arguments;
    final address = args.text('target', max: _most);
    final action = _plain('intent', args.text('intent', max: 200));
    final page = _plain('page', args.text('page', max: 300));
    if (address == null && action == null && page == null) {
      throw const PhoneToolError(
        'Say what to do with "intent" or "target". To just open an app, use '
        'the action app.',
      );
    }
    if (page != null && app == null) {
      throw const PhoneToolError('"page" needs "app".');
    }
    return AppIntent(
      action: action,
      address: address == null ? null : intentAddress(address),
      type: _plain('type', args.text('type', max: 200)),
      appId: app,
      page: page,
      extras: _extrasIn(args.values['extras']),
    );
  }

  Future<String> _appIn(String name) async {
    final apps = await _request.wait(_request.phone.apps.list());
    final app =
        apps.where((app) => app.id == name).firstOrNull ?? _findApp(apps, name);
    if (app == null && !RegExp(r'^\w+(\.\w+)+$').hasMatch(name)) {
      throw PhoneToolError('No app named "$name" is installed.');
    }
    final id = app?.id ?? name;
    refuseProtected(id, app?.name ?? id, app);
    return id;
  }

  static String? _plain(String name, String? value) {
    if (value == null || RegExp(r'^[\w.$+*/;=-]+$').hasMatch(value)) {
      return value;
    }
    throw PhoneToolError('"$name" holds characters that it cannot have.');
  }

  static Map<String, Object> _extrasIn(Object? given) {
    if (given == null) return const {};
    final map = asJsonMap(given);
    if (map == null) {
      throw const PhoneToolError('"extras" must be an object.');
    }
    if (map.length > _mostExtras) {
      throw const PhoneToolError(
        '"extras" has more than $_mostExtras entries.',
      );
    }
    var length = 0;
    final extras = <String, Object>{};
    for (final MapEntry(:key, :value) in map.entries) {
      if (!RegExp(r'^[\w.$-]{1,200}$').hasMatch(key)) {
        throw const PhoneToolError(
          'The names in "extras" hold only letters, digits, dots, dashes and '
          'underscores.',
        );
      }
      extras[key] = switch (value) {
        final String text => text,
        final num number => number,
        final bool flag => flag,
        final List<Object?> list when list.every((it) => it is String) => [
          for (final it in list) it! as String,
        ],
        _ => throw PhoneToolError(
          '"$key" must be a text, a number, true, false or a list of texts.',
        ),
      };
      length += '$value'.length;
    }
    // Nothing of it may be missing on the card.
    if (length > _most) {
      throw const PhoneToolError(
        '"extras" holds more than $_most characters, which the user cannot '
        'see at once.',
      );
    }
    return extras;
  }

  /// The usual ones in words of ours, and the name of any other.
  static String _deed(Phrases say, AppIntent intent) => switch (intent.action) {
    null when intent.address == null && intent.type == null => say(
      'Open the app',
    ),
    null || 'android.intent.action.VIEW' => say('Show this'),
    'android.intent.action.MAIN' => say('Open the app'),
    'android.intent.action.DIAL' => say('Show this number to be called'),
    'android.intent.action.CALL' => say('Call this number at once'),
    'android.intent.action.SEND' ||
    'android.intent.action.SEND_MULTIPLE' => say('Share this'),
    'android.intent.action.SENDTO' => say('Write to this address'),
    'android.intent.action.INSERT' ||
    'android.intent.action.INSERT_OR_EDIT' => say('Add an entry'),
    'android.intent.action.EDIT' => say('Change this'),
    'android.intent.action.DELETE' => say('Delete this'),
    'android.intent.action.SEARCH' ||
    'android.intent.action.WEB_SEARCH' => say('Search for this'),
    final other => quoted(other),
  };
}
