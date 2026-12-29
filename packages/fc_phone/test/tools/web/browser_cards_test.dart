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

  JsonMap script(String action, [JsonMap more = const {}]) => {
    'action': action,
    'site': 'www.Shop.test',
    ...more,
  };

  test('a script stands on the card with where it runs', () async {
    final card = await kit.card(
      'browser_script',
      script('run', {'script': 'const a = 1;\nreturn a;'}),
    );

    expect(card.facts.site, 'shop.test');
    expect(card.facts.content, 'const a = 1;\nreturn a;');
    expect(
      card.action,
      startsWith('Run a script on a web page\nSite: shop.test'),
    );
    expect(card.action, contains('return a;'));
    expect(card.scopeLabel, 'running scripts on shop.test');
    // There is always text of others on a page.
    expect(card.standsAfterStrangers, isTrue);
    expect(card.explanation, contains('“Always” counts here also after'));
    // One yes is for one script.
    expect(card.grants, isEmpty);
  });

  test('nothing of a long script or value is missing on the card', () async {
    final long = '${'a' * 9000}(middle)${'b' * 9000}';
    final running = await kit.card(
      'browser_script',
      script('run', {'script': long}),
    );
    final setting = await kit.card(
      'browser_script',
      script('set', {'where': 'storage', 'name': 'cart', 'value': long}),
    );

    expect(running.facts.content, long);
    expect(running.action, contains(long));
    expect(setting.action, contains(long));
    await expectLater(
      kit.card('browser_script', script('run', {'script': 'a' * 20001})),
      throwsA(anything),
    );
  });

  test('says what is read, set and deleted', () async {
    final reading = await kit.card('browser_script', script('read'));
    final setting = await kit.card(
      'browser_script',
      script('set', {
        'name': 'id',
        'value': '7',
        'domain': 'shop.test',
        'days': 3,
      }),
    );
    final deleting = await kit.card(
      'browser_script',
      script('delete', {'where': 'storage', 'name': 'cart'}),
    );

    expect(reading.action, contains('Read the cookies of a site'));
    expect(reading.facts.content, 'All of it');
    expect(reading.scopeLabel, 'reading what shop.test keeps in the browser');
    expect(setting.facts.content!.split('\n'), [
      'Name: “id”',
      'Value: 7',
      'For all pages below “shop.test”',
      'Days until it ends: 3',
    ]);
    expect(deleting.facts.content, 'Name: “cart”');
    expect({reading.scope, setting.scope}, hasLength(2));
    expect(setting.scope, deleting.scope);
  });

  test('a sign-in has a card and an answer of its own', () async {
    final card = await kit.card(
      'browser_act',
      act([
        {'ref': 'e1', 'name': 'Sign in'},
      ], action: 'sign_in'),
    );
    expect(card.action, startsWith('Sign in on a web page'));
    expect(card.scopeLabel, 'signing in at shop.test');
    expect(card.standsAfterStrangers, isTrue);
  });

  test('keys stand on the card', () async {
    final card = await kit.card(
      'browser_act',
      act([
        {'ref': 'e1', 'name': 'Note', 'key': 'ctrl+a'},
        {'key': 'j'},
      ]),
    );
    expect(card.facts.content!.split('\n'), [
      '1. Press Ctrl + A in “Note”',
      '2. Press J on the page',
    ]);
  });

  test('a place has a card, the look of a page has none to answer', () async {
    final place = await kit.card('browser_tabs', {
      'action': 'place',
      'site': 'shop.test',
      'latitude': 1.5,
      'longitude': 2,
    });
    expect(place.action, contains('Place: 1.5, 2.0'));
    expect(place.scopeLabel, 'telling shop.test a place');
    final view = await kit.card('browser_tabs', {
      'action': 'view',
      'user_agent': 'Special/1',
    });
    expect(view.action, contains('It says that it is “Special/1”'));
  });

  test('where agents are answered nothing is allowed for good', () async {
    for (final (name, arguments) in [
      (
        'browser_script',
        {
          ...script('run', {'script': '1'}),
        },
      ),
      ('browser_script', script('read')),
      ('browser_tabs', {'action': 'place', 'latitude': 1, 'longitude': 1}),
    ]) {
      final card = await kit.card(name, {
        ...arguments,
        'site': 'web.telegram.org',
      });
      expect(card.scope, isNull, reason: name);
      expect(card.standsAfterStrangers, isFalse);
    }
  });
}
