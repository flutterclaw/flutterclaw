import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../screen/protected_apps.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'app_intents.dart';
import 'web_address.dart';

/// Opens a web page, an app, a page of the settings or a place on the map.
final class OpenTool extends PhoneTool {
  final NamedApps _named = NamedApps();

  static List<String> _actions(Phone phone) => [
    'url',
    if (phone.abilities.contains(PhoneAbility.apps) && phone.apps.opensAlone)
      'app',
    if (phone.abilities.contains(PhoneAbility.apps) &&
        phone.apps.pages != null) ...[
      'intent',
      'pages',
    ],
    if (phone.doors.settingsPages.isNotEmpty) 'settings',
    'map',
  ];

  @override
  HostTool? offer(Phone phone) {
    final actions = _actions(phone);
    final pages = [for (final page in phone.doors.settingsPages) page.name];
    return HostTool(
      actionRisks: const {
        'url': ToolRisk.outbound,
        'app': ToolRisk.write,
        'intent': ToolRisk.outbound,
        'pages': ToolRisk.read,
        'settings': ToolRisk.write,
        'map': ToolRisk.write,
      },
      isOwnerOnly: true,
      mayBeDecidedOnPhone: const {'app', 'intent'},
      addressArgument: 'target',
      // An intent can have anything in it, for any app.
      recipients: const {'url': HostRecipient.address('target')},
      descriptor: ToolDescriptor(
        name: 'open',
        toolset: 'phone',
        risk: ToolRisk.outbound,
        needsForeground: !phone.doors.opensFromAnywhere,
        description:
            'Show something to the user on the phone: url opens a web address '
            'or an app link, '
            '${actions.contains('app') ? 'app an app by name, ' : ''}'
            '${actions.contains('settings') ? 'settings a page of the '
                      'settings, ' : ''}'
            'map an address or place in the map.'
            '${actions.contains('intent') ? ' intent starts a page of an app '
                      'with data; pages lists what the app target can be '
                      'started with.' : ''}',
        parameters: schema(
          {
            'action': action(actions),
            'target': string(
              'The address, name'
              '${pages.isEmpty ? '' : ' or page (${pages.join(', ')})'}',
            ),
            if (actions.contains('intent')) ...intentArguments,
          },
          required: ['action', if (!actions.contains('intent')) 'target'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions(request.phone));
    if (action == 'intent') return _intents(request).start();
    // As long as the card can show it, with nothing left out.
    final target = args.require('target', max: 2000);
    final doors = request.phone.doors;
    switch (action) {
      case 'pages':
        return _intents(request).list(target);
      case 'url':
        final address = webAddress(target);
        await request.wait(doors.open(address));
        return answer({'opened': '$address'});
      case 'app':
        return _app(request, target);
      case 'settings':
        final page = SettingsPage.values.asNameMap()[target];
        if (page == null || !doors.settingsPages.contains(page)) {
          throw PhoneToolError(
            'This phone can open these settings pages: '
            '${doors.settingsPages.map((p) => p.name).join(', ')}.',
          );
        }
        await request.wait(doors.openSettings(page));
        return answer({'opened': 'settings: $target'});
      default:
        final query = Uri.encodeQueryComponent(target).replaceAll('+', '%20');
        final address = Uri.parse(
          request.phone.facts.isAndroid
              ? 'geo:0,0?q=$query'
              : 'https://maps.apple.com/?q=$query',
        );
        await request.wait(doors.open(address));
        return answer({'shown_on_map': target});
    }
  }

  AppIntents _intents(ToolRequest request) => AppIntents(
    request,
    request.phone.apps.pages!,
    (apps, name) => switch (_matching(apps, name)) {
      [final app] => app,
      _ => null,
    },
    _named,
  );

  Future<ToolResult> _app(ToolRequest request, String target) async {
    await request.need(PhoneAbility.apps);
    final apps = await request.wait(request.phone.apps.list());
    final found = _matching([
      for (final app in apps)
        if (!isProtected(app)) app,
    ], target);
    if (found.isEmpty) {
      if (_matching(apps, target).firstOrNull case final app?) {
        refuseProtected(app.id, app.name, app);
      }
      throw PhoneToolError('No app named "$target" is installed.');
    }
    if (found.length > 1 &&
        found.first.name.toLowerCase() != target.toLowerCase()) {
      throw PhoneToolError(
        'Several apps match: '
        '${found.take(10).map((app) => oneLineOf(app.name, 60)).join(', ')}. '
        'Give the full name.',
      );
    }
    _named.check(request.context.callId, [found.first]);
    await request.wait(request.phone.apps.open(found.first.id));
    return answer({'opened': found.first.name});
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions(request.phone));
    if (action == 'intent') return _intents(request).describe();
    final target = args.require('target', max: 2000);
    final say = request.say;
    switch (action) {
      case 'pages':
        return card(
          say,
          say('Look up with what an app can be started'),
          operation: action,
          explanation: say('Nothing is opened.'),
          lines: [quoted(target)],
          canBeUndone: true,
          always: (scope: 'pages', label: say('looking up pages of apps')),
        );
      case 'url':
        final address = webAddress(target);
        final isPage = address.isScheme('http') || address.isScheme('https');
        return card(
          say,
          isPage ? say('Open a web page') : say('Open a link of an app'),
          operation: action,
          explanation: isPage
              ? say(
                  'The page opens in the browser or in the app it belongs to.',
                )
              : say('Another app opens and does what the link says.'),
          site: isPage ? address.authority : null,
          lines: [
            say('Address: {address}', {'address': address}),
          ],
          always: isPage
              ? (
                  scope: 'url ${address.origin}',
                  label: say('opening pages of {site}', {
                    'site': address.authority,
                  }),
                )
              : null,
        );
      case 'app':
        final apps = await request.find(
          PhoneAbility.apps,
          request.phone.apps.list,
        );
        final app = _matching([
          for (final app in apps ?? const <PhoneApp>[])
            if (!isProtected(app)) app,
        ], target).firstOrNull;
        _named.show(request.context.callId, [?app]);
        return card(
          say,
          say('Open an app'),
          operation: action,
          explanation: app == null
              ? unknownToPhone(say)
              : say('This app opens on your screen.'),
          lines: [
            quoted(app?.name ?? target),
            if (app != null)
              say('App {name}', {'name': oneLineOf(app.id, 200)}),
            if (app?.care case final care?) explainCare(say, app!.name, care),
          ],
          isDecidedOnPhone: app?.care != null,
          canBeUndone: true,
          always: app == null
              ? null
              : (
                  scope: 'app ${app.id}',
                  label: say('opening {app}', {'app': quoted(app.name)}),
                ),
        );
      case 'settings':
        return card(
          say,
          say('Open the settings of the phone'),
          operation: action,
          explanation: say('Only you can change something there.'),
          lines: [
            say('Page {name}', {'name': quoted(target)}),
          ],
          canBeUndone: true,
          always: (scope: 'settings', label: say('opening the settings')),
        );
      default:
        return card(
          say,
          say('Show a place on the map'),
          operation: action,
          explanation: say('The map opens and searches for this.'),
          lines: [quoted(target, max: 2000)],
          canBeUndone: true,
          always: (scope: 'map', label: say('showing places on the map')),
        );
    }
  }

  /// The apps called [name], or else those whose name begins with it or has it
  /// inside.
  static List<PhoneApp> _matching(List<PhoneApp> apps, String name) {
    final wanted = name.toLowerCase();
    List<PhoneApp> those(bool Function(String name) test) => [
      for (final app in apps)
        if (test(app.name.toLowerCase())) app,
    ];
    final same = those((name) => name == wanted);
    if (same.isNotEmpty) return same;
    final begins = those((name) => name.startsWith(wanted));
    return begins.isNotEmpty ? begins : those((name) => name.contains(wanted));
  }
}
