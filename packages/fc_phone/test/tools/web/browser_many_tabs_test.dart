import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'tool_kit.dart';

/// Tabs on a fake phone: how many there are, and what becomes of them.
void main() {
  late ToolKit kit;

  setUp(() {
    kit = ToolKit(
      browserTools(
        addresses: WebAddresses(
          lookup: (_) async => [InternetAddress('93.184.216.34')],
        ),
      ),
    );
    for (var i = 1; i <= 6; i++) {
      kit.phone.webViews!.pages['https://$i.test/'] = FakePage(
        title: 'Page $i',
        run: (_, arguments) => switch (arguments['op']) {
          'snapshot' => {'text': '"Page $i"\n', 'next': 2, 'title': 'Page $i'},
          _ => {'stale': true},
        },
      );
    }
  });

  Future<String> open(int number, {bool isNew = true, String session = 's1'}) =>
      kit
          .call('browser_navigate', {
            'url': '$number.test/',
            'new_tab': isNew,
          }, session: session)
          .then((result) => result.text);

  Future<String> list() => kit.ok('browser_tabs', {'action': 'list'});

  test('a conversation has five at most', () async {
    for (var i = 1; i <= 5; i++) {
      expect(await open(i), contains('"Page $i"'));
    }
    expect(await open(6), contains('5 tabs are open'));
    await kit.ok('browser_tabs', {'action': 'close', 'tab': 2});
    expect(await open(6), contains('"Page 6"'));
    expect((await list()).split('\n').last, startsWith('Tab 6 (current)'));
    expect(
      await kit.refused('browser_tabs', {'action': 'switch', 'tab': 2}),
      contains('There is no tab 2'),
    );
  });

  test('a tab in which nothing came is not left behind', () async {
    await open(1, isNew: false);
    final refused = await kit.refused('browser_navigate', {
      'url': 'http://192.168.1.1/',
      'new_tab': true,
    });
    expect(refused, contains('local network'));
    expect(await list(), startsWith('Tab 1 (current)'));
    expect((await list()).split('\n'), hasLength(1));
  });

  test('when the system closes one, the others stay', () async {
    await open(1);
    await open(2);
    final views = kit.phone.webViews!.opened;
    views.last.report(const WebNews(WebNewsKind.crashed, ''));
    expect(
      await kit.refused('browser_snapshot', {}),
      allOf(contains('closed tab 2'), contains('tab 1')),
    );
    expect(await kit.ok('browser_snapshot', {}), contains('"Page 1"'));
    expect(views.last.isClosed, isTrue);
  });

  test('the last one takes the conversation with it', () async {
    await open(1);
    expect(
      await kit.ok('browser_tabs', {'action': 'close', 'tab': 1}),
      'No tab is open.',
    );
    expect(
      await kit.refused('browser_snapshot', {}),
      contains('No page is open'),
    );
  });

  test('another conversation gets its place', () async {
    for (var i = 1; i <= 5; i++) {
      await open(i);
    }
    for (var i = 1; i <= 3; i++) {
      await open(i, session: 's2');
    }
    expect(await open(4, session: 's2'), contains('"Page 4"'));
    final views = kit.phone.webViews!.opened;
    expect([for (final view in views) view.isClosed].take(5), [
      for (var i = 0; i < 5; i++) isTrue,
    ]);
    expect(await kit.refused('browser_snapshot', {}), contains('another'));
  });

  test('a new tab works like the one before it', () async {
    await open(1);
    await kit.ok('browser_tabs', {
      'action': 'view',
      'as': 'desktop',
      'block': ['fonts'],
    });
    await open(2);
    final worn = kit.phone.webViews!.opened.last.worn;
    expect(worn.width, 1280);
    expect(worn.userAgent, contains('Windows'));
    expect(worn.blocked, {PageLoads.fonts});
  });
}
