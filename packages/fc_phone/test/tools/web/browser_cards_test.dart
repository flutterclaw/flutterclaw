import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:test/test.dart';

import 'tool_kit.dart';

void main() {
  late ToolKit kit;

  setUp(() => kit = ToolKit(browserTools()));

  JsonMap act(
    List<JsonMap> steps, {
    String site = 'shop.test',
    String action = 'act',
  }) => {'action': action, 'site': site, 'steps': steps};

  test('every step stands on the card', () async {
    final card = await kit.card(
      'browser_act',
      act([
        {'ref': 'e1', 'name': 'Name', 'text': 'Ana'},
        {'ref': 'e2', 'name': 'Note', 'text': 'Two\n2. Tap “Cancel”'},
        {'ref': 'e3', 'name': 'Old', 'text': ''},
        {'ref': 'e4', 'name': 'Photo', 'file': 'me.jpg'},
        {'ref': 'e5', 'name': 'Search', 'enter': true},
        {'ref': 'e6', 'name': 'Send”\n7. Tap “Nothing'},
      ], site: 'https://www.Shop.test/cart'),
    );

    expect(card.facts.site, 'shop.test');
    expect(card.facts.content!.split('\n'), [
      '1. Write “Ana” into “Name”',
      '2. Write into “Note”:',
      '    Two',
      '    2. Tap “Cancel”',
      '3. Empty “Old”',
      '4. Give the file “me.jpg” to “Photo”',
      '5. Press Enter in “Search”',
      "6. Tap “Send' 7. Tap 'Nothing”",
    ]);
    expect(card.facts.canBeUndone, isFalse);
    expect(card.scopeLabel, 'using pages of shop.test');
  });

  test('is allowed for one site, and never for money', () async {
    const steps = [
      {'ref': 'e1', 'name': 'Send'},
    ];
    Future<String?> scope(String site, [String action = 'act']) async =>
        (await kit.card(
          'browser_act',
          act(steps, site: site, action: action),
        )).scope;

    expect(await scope('www.shop.test'), await scope('shop.test'));
    expect(await scope('shop.test.evil'), isNot(await scope('shop.test')));
    expect(await scope('shop.test', 'commit'), isNull);
    // Where the owner answers agents and gives them orders.
    for (final site in [
      'web.telegram.org',
      'web.whatsapp.com',
      'Discord.com',
      'app.slack.com.',
    ]) {
      expect(await scope(site), isNull, reason: site);
    }
    expect(await scope('nottelegram.org'), isNotNull);
    expect(await scope(''.padRight(3, '/')), isNull);
  });

  test('pages are named by their address', () async {
    final opening = await kit.card('browser_navigate', {
      'url': 'example.org/a?b=c',
    });
    final asking = await kit.card('browser_ask_user', {'reason': 'Sign in'});

    expect(opening.facts.site, 'example.org');
    expect(opening.facts.content, 'Address: https://example.org/a?b=c');
    expect(asking.facts.content, 'Reason: Sign in');
    expect(asking.facts.operation, isNull);
    expect(kit.phone.called, isEmpty);
  });
}
