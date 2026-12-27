import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'web_address.dart';

/// Opens a web page, an app, a page of the settings or a place on the map.
final class OpenTool extends PhoneTool {
  const OpenTool();

  static List<String> _actions(Phone phone) => [
    'url',
    if (phone.abilities.contains(PhoneAbility.apps)) 'app',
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
        'settings': ToolRisk.write,
        'map': ToolRisk.write,
      },
      descriptor: ToolDescriptor(
        name: 'open',
        toolset: 'phone',
        risk: ToolRisk.outbound,
        needsForeground: true,
        description:
            'Show something to the user on the phone: url opens a web address '
            'or an app link, '
            '${actions.contains('app') ? 'app an app by name, ' : ''}'
            '${actions.contains('settings') ? 'settings a page of the '
                      'settings, ' : ''}'
            'map an address or place in the map.',
        parameters: schema(
          {
            'action': action(actions),
            'target': string(
              'The address, name'
              '${pages.isEmpty ? '' : ' or page (${pages.join(', ')})'}',
            ),
          },
          required: ['action', 'target'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions(request.phone));
    // As long as the card can show it, with nothing left out.
    final target = args.require('target', max: 2000);
    final doors = request.phone.doors;
    switch (action) {
      case 'url':
        final address = webAddress(target);
        await request.wait(doors.open(address));
        return answer({'opened': '$address'}, summary: 'Opened');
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
        return answer({'opened': 'settings: $target'}, summary: 'Settings');
      default:
        final query = Uri.encodeQueryComponent(target).replaceAll('+', '%20');
        final address = Uri.parse(
          request.phone.facts.isAndroid
              ? 'geo:0,0?q=$query'
              : 'https://maps.apple.com/?q=$query',
        );
        await request.wait(doors.open(address));
        return answer({'shown_on_map': target}, summary: 'Map');
    }
  }

  Future<ToolResult> _app(ToolRequest request, String target) async {
    await request.need(PhoneAbility.apps);
    final apps = await request.wait(request.phone.apps.list());
    final wanted = target.toLowerCase();
    List<PhoneApp> matching(bool Function(String name) test) => [
      for (final app in apps)
        if (test(app.name.toLowerCase())) app,
    ];
    var found = matching((name) => name == wanted);
    if (found.isEmpty) found = matching((name) => name.startsWith(wanted));
    if (found.isEmpty) found = matching((name) => name.contains(wanted));
    if (found.isEmpty) {
      throw PhoneToolError('No app named "$target" is installed.');
    }
    if (found.length > 1 && found.first.name.toLowerCase() != wanted) {
      throw PhoneToolError(
        'Several apps match: '
        '${found.take(10).map((app) => oneLineOf(app.name, 60)).join(', ')}. '
        'Give the full name.',
      );
    }
    await request.wait(request.phone.apps.open(found.first.id));
    return answer({'opened': found.first.name}, summary: 'App opened');
  }
}
